import AppKit

/// The panel's Controls card: the Speed slider and one icon-only capsule for what people change every day (Roam, Shiny, Sound, Focus, Default portal on
/// a Mac with a notch) in groups with dividers between them, ending with Sync and the Games button. Each pill goes through the same code as the matching Settings row, and the Settings window is rebuilt after a change so
/// both stay in step.
final class ControlsView: PanelCard {
    static let height: CGFloat = 44 + 4 + 32 + 10
    private unowned let app: AppDelegate
    let speed: SliderRowView
    private let row = IconRow()
    private let roam: ControlCell, shiny: ControlCell, sound: ControlCell, focus: ControlCell, games: ControlCell, portal: ControlCell, sleep: ControlCell, sync: ControlCell

    init(app: AppDelegate, width: CGFloat, onGames: @escaping () -> Void) {
        self.app = app
        speed = SliderRowView(title: "Speed", low: "tortoise.fill", high: "hare.fill", range: speedRange, value: Double(app.walker.speed), width: width,
                              format: { Words.speed($0) }) { [weak app] v in app?.setSpeed(v) }
        speed.liveFormat = { "\(Words.speed($0)) · \(Int($0.rounded()))" }
        speed.iconJumps = true
        speed.resetValue = defaultSpeed
        speed.autoresizingMask = []
        roam = ControlCell(symbol: "figure.walk", title: "Roam", tip: "wander with random stops")
        shiny = ControlCell(symbol: "sparkles", title: "Shiny", tip: "show the alternate colours")
        sound = ControlCell(symbol: "speaker.wave.2.fill", offSymbol: "speaker.slash.fill", title: "Sound", tip: "tiny 8-bit sounds on key moments")
        focus = ControlCell(symbol: "hourglass", title: "Focus", tip: "start a Focus; click again to stop")
        portal = ControlCell(symbol: "circle.dotted", title: "Default portal", tip: "put the notch portals on the real notch")
        sleep = ControlCell(symbol: "moon.zzz.fill", offSymbol: "moon.zzz", title: "Sleep at night", tip: "lie down during bedtime")
        sync = ControlCell(symbol: "arrow.triangle.2.circlepath", title: "Sync", tip: "line this buddy's animations up again (keeps your own edits)", plain: false, action: true)
        games = ControlCell(symbol: "gamecontroller.fill", title: "Games", tip: "play a game in the menu bar", plain: true)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        addSubview(speed)
        speed.frame = NSRect(x: 0, y: 0, width: width, height: 44)
        // Wander, Sleep, Focus, Sound, Shiny | Notch (notched Macs only) | Sync | Games: a divider where each group starts
        let groups: [[ControlCell]] = [[roam, sleep, focus, sound, shiny]] + (Walker.hardwareNotch() != nil ? [[portal]] : []) + [[sync], [games]]
        for (i, g) in groups.enumerated() { g.first?.dividerBefore = i > 0 }
        row.cells = groups.flatMap { $0 }   // no notch: no portal cell
        addSubview(row)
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
        portal.onTap = { [weak self] in
            guard let self, self.app.notchPortal else { return }
            self.app.setNotchDefault(!self.app.walker.notchUseDefault); self.changed()
        }
        sleep.onTap = { [weak self] in
            guard let self else { return }
            self.app.setNapEnabled(!self.app.napEnabled); self.changed()
        }
        sync.onTap = { [weak self] in
            guard let self, let p = self.app.spritePath, !self.app.resyncRunning else { return }
            self.app.runResync([p], .autoOnly) { [weak self] _ in self?.refresh() }   // the same re-sync the studio and Settings run; looks you set yourself are kept
            self.refresh()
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
        sleep.setOn(app.napEnabled)
        let packed = app.spritePath.map { !packVariants(of: $0).isEmpty } ?? false
        sync.setOn(app.resyncRunning)
        sync.setEnabled(packed, why: "Sync works on Pokémon packs with several animations")
        portal.setOn(app.walker.notchUseDefault)
        let portalOn = app.notchPortal
        portal.setEnabled(portalOn, why: "Turn on Jump through the notch in Settings first")
        switch app.focusPhase {
        case .idle: focus.setOn(false); focus.setBadge(nil)
        case .focusing, .breaking:
            let left = max(0, app.focusEnds?.timeIntervalSinceNow ?? 0) / app.focusUnit
            focus.setOn(true); focus.setBadge(left < 1 ? "<1" : "\(Int(left.rounded(.up)))")
        }
    }

    override func layout() {
        super.layout()
        row.frame = NSRect(x: 12, y: 48, width: bounds.width - 24, height: 32)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The capsule: one rounded 32 pt shape holding the icon cells, with a divider before the Games action. Left / Right move between cells, Space or
/// Return activates the focused one.
final class IconRow: NSView {
    var cells: [ControlCell] = [] { didSet { oldValue.forEach { $0.removeFromSuperview() }; cells.forEach { addSubview($0) }; needsLayout = true; needsDisplay = true } }
    private(set) var focusIndex: Int? { didSet { cells.enumerated().forEach { $0.element.focused = $0.offset == focusIndex && window?.firstResponder === self } } }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let n = CGFloat(max(cells.count, 1)), w = bounds.width / n
        for (i, c) in cells.enumerated() { c.frame = NSRect(x: CGFloat(i) * w, y: 0, width: w, height: bounds.height) }
    }
    private var dividerXs: [CGFloat] { cells.filter { $0.dividerBefore }.map { $0.frame.minX } }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let cap = NSBezierPath(roundedRect: r, xRadius: 16, yRadius: 16)
        Theme.buttonFill.setFill(); cap.fill()
        for x in dividerXs { Theme.cardStroke.setFill(); NSRect(x: x - 0.5, y: (bounds.height - 14) / 2, width: 1, height: 14).fill() }
    }

    override func becomeFirstResponder() -> Bool { if focusIndex == nil { focusIndex = 0 }; cells.enumerated().forEach { $0.element.focused = $0.offset == focusIndex }; return true }
    override func resignFirstResponder() -> Bool { cells.forEach { $0.focused = false }; return true }
    override func keyDown(with event: NSEvent) {
        let f = focusIndex ?? 0
        switch event.keyCode {
        case 123: focusIndex = max(f - 1, 0)
        case 124: focusIndex = min(f + 1, cells.count - 1)
        case 36, 49, 76: if cells.indices.contains(f) { cells[f].activate() }
        default: super.keyDown(with: event)
        }
    }
    func focus(_ c: ControlCell) { focusIndex = cells.firstIndex { $0 === c } }
}

/// One icon-only cell of the capsule. On = a bold Pokéball red icon; off = a soft icon, a white wash on hover. 120 ms fade
/// between states (none with Reduce Motion). Focus shows the minutes left as a tiny number under its icon while it runs.
final class ControlCell: NSView {
    var onTap: (() -> Void)?
    private let symbol: String, offSymbol: String?
    private let title: String
    let plain: Bool
    var dividerBefore = false   // a thin divider is drawn on this cell's left edge (the start of a group)
    private var on = false
    private var enabled = true
    private var badge: String?
    private let baseTip: String
    var focused = false { didSet { if focused != oldValue { needsDisplay = true } } }
    private var hover = false { didSet { fade() } }
    private var pressed = false { didSet { fade() } }
    override var isFlipped: Bool { true }

    let action: Bool   // a button that does something (Sync): not a switch, but no divider before it either
    init(symbol: String, offSymbol: String? = nil, title: String, tip: String, plain: Bool = false, action: Bool = false) {
        self.action = action
        self.symbol = symbol; self.offSymbol = offSymbol; self.title = title; self.plain = plain; baseTip = tip
        super.init(frame: .zero)
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(plain || action ? .button : .checkBox); setAccessibilityLabel(title)
        setAccessibilityValue(plain || action ? nil : "off")
        updateTip()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var why: String?
    private func updateTip() { toolTip = !enabled ? (why ?? title) : "\(title): \(baseTip)" + (on && !plain ? " (on)" : "") }
    private func fade() {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { let t = CATransition(); t.type = .fade; t.duration = 0.12; layer?.add(t, forKey: "state") }
        needsDisplay = true
    }
    func setOn(_ v: Bool) { guard v != on else { return }; on = v; setAccessibilityValue(action ? (v ? "working" : nil) : (v ? "on" : "off")); updateTip(); fade() }
    func setBadge(_ s: String?) { guard s != badge else { return }; badge = s; setAccessibilityValue(s.map { "\($0) minutes left" } ?? (on ? "on" : "off")); fade() }
    func setEnabled(_ e: Bool, why: String) {
        guard e != enabled else { return }
        enabled = e; self.why = e ? nil : why
        updateTip(); setAccessibilityEnabled(e); window?.invalidateCursorRects(for: self); fade()
    }
    func activate() { if enabled { onTap?() } }

    override func draw(_ dirtyRect: NSRect) {
        let cellR = bounds.insetBy(dx: 2, dy: 2)
        let lit = on && !plain
        // On = the icon itself turns Pokéball red and bold; hover and press only make the icon bolder (no wash, no pill).
        let ink: NSColor = lit ? (ToggleControl.ballRed.blended(withFraction: pressed ? 0.06 : 0, of: .black) ?? ToggleControl.ballRed) : (enabled ? Theme.inkSoft : Theme.inkFaint)
        let name = (!on && offSymbol != nil) ? offSymbol! : symbol
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: (lit || pressed) ? 17 : 15, weight: (lit || pressed) ? .black : ((enabled && hover) ? .heavy : .medium)).applying(.init(paletteColors: [ink]))) {
            let dy: CGFloat = (lit && badge != nil) ? -5 : 0
            img.draw(in: NSRect(x: bounds.midX - img.size.width / 2, y: bounds.midY - img.size.height / 2 + dy, width: img.size.width, height: img.size.height))
        }
        if lit, let b = badge {
            let a = NSAttributedString(string: b, attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .heavy), .foregroundColor: ToggleControl.ballRed])
            a.draw(at: NSPoint(x: bounds.midX - a.size().width / 2, y: bounds.midY + 3))
        }
        if focused { let f = NSBezierPath(roundedRect: cellR.insetBy(dx: -1, dy: -1), xRadius: 15, yRadius: 15); NSColor.keyboardFocusIndicatorColor.setStroke(); f.lineWidth = 2; f.stroke() }
    }
    override func resetCursorRects() { if enabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseEntered(with event: NSEvent) { hover = enabled }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { if enabled { pressed = true; (superview as? IconRow)?.focus(self) } }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil)); let was = pressed; pressed = false
        if inside, was, enabled { onTap?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { activate(); return enabled }
}
