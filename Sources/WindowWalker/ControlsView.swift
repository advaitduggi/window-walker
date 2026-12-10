import AppKit

/// The panel's Controls card: the Speed slider and a row of pill toggles for what people change every day (Roam, Shiny, Sound, Focus) plus
/// the Games button. Each pill goes through the same code as the matching Settings row, and the Settings window is rebuilt after a change so
/// both stay in step.
final class ControlsView: PanelCard {
    static let height: CGFloat = 4 + 44 + 4 + 28 + 10
    private unowned let app: AppDelegate
    let speed: SliderRowView
    private var pills: [PillToggle] = []
    private let roam: PillToggle, shiny: PillToggle, sound: PillToggle, focus: PillToggle, games: PillToggle

    init(app: AppDelegate, width: CGFloat, onGames: @escaping () -> Void) {
        self.app = app
        speed = SliderRowView(title: "Speed", low: "tortoise.fill", high: "hare.fill", range: speedRange, value: Double(app.walker.speed), width: width,
                              format: { Words.speed($0) }) { [weak app] v in app?.setSpeed(v) }
        speed.liveFormat = { "\(Words.speed($0)) · \(Int($0.rounded()))" }
        speed.iconJumps = true
        speed.resetValue = defaultSpeed
        speed.autoresizingMask = []
        roam = PillToggle(symbol: "figure.walk", title: "Roam", tip: "Wander with random stops")
        shiny = PillToggle(symbol: "sparkles", title: "Shiny", tip: "Show the alternate colours")
        sound = PillToggle(symbol: "speaker.wave.2.fill", title: "Sound", tip: "Tiny 8-bit sounds on key moments")
        focus = PillToggle(symbol: "hourglass", title: "Focus", tip: "Start a Focus; click again to stop")
        games = PillToggle(symbol: "gamecontroller.fill", title: "Games", tip: "Play a game in the menu bar", plain: true)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        addSubview(speed)
        speed.frame = NSRect(x: 0, y: 4, width: width, height: 44)
        pills = [roam, shiny, sound, focus, games]
        for p in pills { addSubview(p) }
        roam.onTap = { [weak self] in
            guard let self else { return }
            self.app.setWander(!self.app.walker.wander); self.changed()
        }
        shiny.onTap = { [weak self] in
            guard let self, self.app.hasShinyArt(self.app.spritePath) else { return }
            self.app.setShiny(!self.app.isShiny(self.app.spritePath), for: self.app.spritePath); self.changed()
        }
        sound.onTap = { [weak self] in
            guard let self else { return }
            self.app.setChirps(!Chirps.enabled); self.changed()
        }
        focus.onTap = { [weak self] in
            guard let self else { return }
            if self.app.focusPhase == .idle { self.app.startFocus() } else { self.app.stopFocus() }
            self.changed()
        }
        games.onTap = onGames
        refresh()
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func changed() {
        refresh()
        app.panel.refreshLive()
        app.settingsWindow?.rebuildPage()   // the Settings rows follow
    }

    /// Reads every pill's state from the app.
    func refresh() {
        roam.setOn(app.walker.wander)
        let hasShiny = app.hasShinyArt(app.spritePath)
        shiny.setOn(hasShiny && app.isShiny(app.spritePath))
        shiny.setEnabled(hasShiny, why: "No shiny art for this buddy")
        sound.setOn(Chirps.enabled)
        switch app.focusPhase {
        case .idle: focus.setOn(false); focus.setTitle("Focus")
        case .focusing, .breaking:
            let left = max(0, app.focusEnds?.timeIntervalSinceNow ?? 0) / app.focusUnit
            focus.setOn(true); focus.setTitle(left < 1 ? "<1 min" : "\(Int(left.rounded(.up))) min")
        }
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = 12, gap: CGFloat = 6, n = CGFloat(pills.count)
        let w = (bounds.width - 2 * inset - (n - 1) * gap) / n
        for (i, p) in pills.enumerated() { p.frame = NSRect(x: inset + CGFloat(i) * (w + gap), y: 52, width: w, height: 28) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A pill toggle: a 28 pt single-row pill, icon then a short label. Pokéball red when on, white when off; fades between the two in 120 ms. `plain` = a button, never lit.
final class PillToggle: NSView {
    var onTap: (() -> Void)?
    private let symbol: String
    private var title: String
    private let plain: Bool
    private var on = false
    private var enabled = true
    private var disabledWhy: String?
    private let baseTip: String
    private var hover = false { didSet { fade() } }
    private var pressed = false { didSet { fade() } }
    override var isFlipped: Bool { true }

    init(symbol: String, title: String, tip: String, plain: Bool = false) {
        self.symbol = symbol; self.title = title; self.plain = plain; baseTip = tip
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = tip
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(plain ? .button : .checkBox); setAccessibilityLabel(title)
        setAccessibilityValue(plain ? nil : "off")
    }
    required init?(coder: NSCoder) { fatalError() }

    private func fade() {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { let t = CATransition(); t.type = .fade; t.duration = 0.12; layer?.add(t, forKey: "state") }
        needsDisplay = true
    }
    func setOn(_ v: Bool) { guard v != on else { return }; on = v; setAccessibilityValue(v ? "on" : "off"); fade() }
    func setTitle(_ s: String) { guard s != title else { return }; title = s; setAccessibilityLabel(s); needsDisplay = true }
    func setEnabled(_ e: Bool, why: String) {
        guard e != enabled else { return }
        enabled = e; disabledWhy = e ? nil : why
        toolTip = e ? baseTip : why
        setAccessibilityEnabled(e)
        fade()
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
        let lit = on && !plain
        if lit { (ToggleControl.ballRed.blended(withFraction: pressed ? 0.06 : 0, of: .black) ?? ToggleControl.ballRed).withAlphaComponent(hover ? 1 : 0.92).setFill() }
        else { NSColor.white.withAlphaComponent((enabled ? (hover ? 0.78 : 0.55) : 0.3) - (pressed ? 0.06 : 0)).setFill() }
        path.fill()
        (lit ? ToggleControl.ballRed.withAlphaComponent(0.4) : Theme.cardStroke).setStroke(); path.lineWidth = 1; path.stroke()
        let ink: NSColor = lit ? .white : (enabled ? Theme.ink : Theme.inkFaint)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [ink])))
        let iconW = (img?.size.width ?? 0) + 4
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: ink, .paragraphStyle: para])
        let tw = min(ceil(a.size().width), max(bounds.width - 8 - iconW, 10))
        let x0 = (bounds.width - iconW - tw) / 2
        img?.draw(in: NSRect(x: x0, y: (bounds.height - (img?.size.height ?? 0)) / 2, width: img?.size.width ?? 0, height: img?.size.height ?? 0))
        a.draw(with: NSRect(x: x0 + iconW, y: (bounds.height - 14) / 2, width: tw, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    override func resetCursorRects() { if enabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { if enabled { pressed = true } }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil)); let was = pressed; pressed = false
        if inside, was, enabled { onTap?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { enabled }
    override func keyDown(with event: NSEvent) { if enabled, [36, 49, 76].contains(event.keyCode) { onTap?() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { if enabled { onTap?() }; return enabled }
}
