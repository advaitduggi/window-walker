import AppKit

/// The header card, laid out like PokeBar's: the current buddy's picture on a small tile, its name, what it is doing right now in
/// plain words with a coloured status dot (it pulses while Claude is working), and three round buttons: the pokéball opens the
/// buddy picker beside the panel (and spins while it is open), the gear opens More (login, help, reset, quit) and the power button
/// shows or hides the buddy.
final class HeroView: NSView {
    static let height: CGFloat = 76
    private let statusLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let ball: CircleButton
    private let power: CircleButton
    private var gamesButton: CircleButton?
    private var nameField: NSTextField?
    private var baseTextX: CGFloat = 0, baseTextWidth: CGFloat = 0
    private var actionButton: CircleButton?
    private var actionSymbol: String?

    /// A button right of the portrait for something only you can ask for right now ("Wake up" while it sleeps, "End Focus" during a
    /// Focus): it appears for as long as the action makes sense and the text beside it makes room. `nil` removes it.
    func setAction(symbol: String?, label: String, tint: NSColor, onTap: @escaping () -> Void) {
        guard symbol != actionSymbol else { return }
        actionSymbol = symbol
        actionButton?.removeFromSuperview(); actionButton = nil
        var shift: CGFloat = 0
        if let symbol {
            let b = CircleButton(symbol: symbol, tint: tint, label: label, onTap: onTap)
            b.toolTip = label
            b.frame.origin = NSPoint(x: baseTextX - 2, y: (Self.height - CircleButton.size) / 2)
            addSubview(b)
            actionButton = b
            shift = CircleButton.size + 6
        }
        let x = baseTextX + shift, w = baseTextWidth - shift
        nameField?.frame = NSRect(x: x, y: 15, width: w, height: 22)
        dot.frame.origin.x = x
        statusLabel.frame = NSRect(x: x + 13, y: 41, width: w - 13, height: 16)
    }
    private var enabled: Bool
    var onToggle: ((Bool) -> Void)?
    var onPicker: (() -> Void)?
    var onSettings: (() -> Void)?
    var onGames: (() -> Void)?
    var onPortraitTap: (() -> Void)?
    private var tileView: PortraitTile?
    /// While the buddy sleeps its portrait carries a very faint glow in its type's colour and a click on it wakes it.
    func setSleeping(_ on: Bool, glow: NSColor) { tileView?.setSleeping(on, glow: glow) }

    override var isFlipped: Bool { true }

    init(width: CGFloat, name: String, status: String, statusColor: NSColor, pulsing: Bool, preview: CGImage?, on: Bool) {
        enabled = on
        var toggle: (() -> Void)?
        var picker: (() -> Void)?
        var settings: (() -> Void)?
        var games: (() -> Void)?
        ball = CircleButton(picture: pokeballIcon(side: 16), label: "Choose your buddy") { picker?() }
        let pad = CircleButton(symbol: "gamecontroller.fill", label: "Games") { games?() }
        gamesButton = pad
        let gear = CircleButton(symbol: "gearshape.fill", label: "More: login, help, reset, quit") { settings?() }
        power = CircleButton(symbol: "power", tint: on ? ToggleControl.ballRed : Theme.inkSoft, label: "Show or hide your buddy") { toggle?() }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        toggle = { [weak self] in guard let self else { return }; self.setOn(!self.enabled); self.onToggle?(self.enabled) }
        picker = { [weak self] in self?.onPicker?() }
        settings = { [weak self] in self?.onSettings?() }
        games = { [weak self] in self?.onGames?() }
        autoresizingMask = [.width]
        let inset: CGFloat = 12
        let tile = PortraitTile(frame: NSRect(x: inset, y: 12, width: 52, height: 52))
        tile.wantsLayer = true
        tile.layer?.backgroundColor = NSColor.clear.cgColor
        tile.onTap = { [weak self] in self?.onPortraitTap?() }
        tileView = tile
        let picture = NSView(frame: tile.bounds)   // a layer, so small portraits scale up with hard pixels
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 8
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        picture.layer?.contents = preview
        pictureView = picture
        picture.layer?.contentsGravity = .resizeAspect
        picture.layer?.magnificationFilter = .nearest
        tile.addSubview(picture)
        addSubview(tile)

        // The three round buttons at the right, 8 pt apart.
        let s = CircleButton.size
        var x = width - inset - s * 4 - 24
        for b in [ball, pad, gear, power] {
            b.frame.origin = NSPoint(x: x, y: (Self.height - s) / 2)
            b.autoresizingMask = [.minXMargin]
            addSubview(b)
            x += s + 8
        }

        let textX = inset + 52 + 12
        let textWidth = width - textX - inset - (s * 4 + 24) - 8
        let nameLabel = NSTextField(labelWithString: name)
        nameLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        nameLabel.textColor = Theme.ink
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.frame = NSRect(x: textX, y: 15, width: textWidth, height: 22)
        dot.wantsLayer = true
        dot.frame = NSRect(x: textX, y: 46, width: 7, height: 7)
        dot.layer?.cornerRadius = 3.5
        statusLabel.font = .systemFont(ofSize: 13, weight: .regular)
        statusLabel.textColor = Theme.inkSoft
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.frame = NSRect(x: textX + 13, y: 41, width: textWidth - 13, height: 16)
        [nameLabel, dot, statusLabel].forEach(addSubview)
        nameField = nameLabel; baseTextX = textX; baseTextWidth = textWidth
        setStatus(status, color: statusColor, pulsing: pulsing)
        setAccessibilityLabel("Buddy")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) { Theme.paintCard(in: bounds, fill: Theme.headerFill, stroke: Theme.headerStroke) }

    private var pictureView: NSView?
    /// The buddy's face (its portrait for what it is going through right now).
    func setPicture(_ image: CGImage?) { if let image { pictureView?.layer?.contents = image } }

    func setStatus(_ text: String, color: NSColor, pulsing: Bool) {
        statusLabel.stringValue = text
        dot.layer?.backgroundColor = color.cgColor
        dot.layer?.removeAnimation(forKey: "pulse")
        if pulsing {   // alive while Claude works; only runs while the panel is open
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.25; a.duration = 0.8; a.autoreverses = true; a.repeatCount = .infinity
            dot.layer?.add(a, forKey: "pulse")
        }
    }

    /// The power button's state: red while the buddy is out, grey while it rests in its ball.
    func setOn(_ on: Bool) {
        enabled = on
        power.tint = on ? ToggleControl.ballRed : Theme.inkSoft
    }

    /// The pokéball spins while the picker is open.
    func setPicker(open: Bool) { ball.spin(open) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The buddy's portrait square. Asleep, it glows very faintly (the glow breathes slowly while the panel is open) and clicking it wakes the buddy.
final class PortraitTile: NSView {
    var onTap: (() -> Void)?
    private(set) var sleeping = false
    override var isFlipped: Bool { true }
    private let ring = CAShapeLayer()
    private let badge = CALayer()
    func setSleeping(_ on: Bool, glow: NSColor) {
        guard let l = layer else { return }
        if on == sleeping { ring.strokeColor = glow.cgColor; l.shadowColor = glow.cgColor; return }   // same state: keep the pulsing going
        sleeping = on
        for k in ["glow", "ringPulse", "ringBreathe", "badgeBob"] { l.removeAnimation(forKey: k); ring.removeAllAnimations(); badge.removeAllAnimations() }
        l.shadowColor = glow.cgColor
        l.shadowOffset = .zero
        l.shadowRadius = 14
        l.shadowOpacity = on ? 0.22 : 0
        toolTip = on ? "Wake up" : nil
        setAccessibilityLabel(on ? "Buddy portrait: click to wake up" : "Buddy portrait")
        ring.removeFromSuperlayer(); badge.removeFromSuperlayer()
        if on {
            // A ring outside the tile that breathes in the type's colour ...
            // The ring's inner edge sits exactly on the portrait's edge (no gap); it pulses by its glow spreading outward, never by moving away.
            ring.frame = bounds.insetBy(dx: -2.5, dy: -2.5)
            ring.path = CGPath(roundedRect: ring.bounds.insetBy(dx: 1.25, dy: 1.25), cornerWidth: 9.25, cornerHeight: 9.25, transform: nil)
            ring.fillColor = nil; ring.strokeColor = glow.cgColor; ring.lineWidth = 2.5
            ring.shadowColor = glow.cgColor; ring.shadowOffset = .zero; ring.shadowRadius = 8; ring.shadowOpacity = 0.5
            l.addSublayer(ring)
            let pulse = CABasicAnimation(keyPath: "opacity"); pulse.fromValue = 0.45; pulse.toValue = 0.9
            let spread = CABasicAnimation(keyPath: "shadowRadius"); spread.fromValue = 3; spread.toValue = 12
            let soft = CABasicAnimation(keyPath: "shadowOpacity"); soft.fromValue = 0.15; soft.toValue = 0.6
            for a in [pulse, spread, soft] { a.duration = 0.9; a.autoreverses = true; a.repeatCount = .infinity; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut) }
            ring.add(pulse, forKey: "ringPulse"); ring.add(spread, forKey: "ringSpread"); ring.add(soft, forKey: "ringSoft")
            // ... and a small sun badge on the corner: the "tap me" mark.
            let d: CGFloat = 15
            badge.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            badge.position = CGPoint(x: bounds.maxX - 4, y: bounds.minY + 4)
            badge.cornerRadius = d / 2
            badge.backgroundColor = NSColor.systemOrange.cgColor
            badge.borderColor = NSColor.white.cgColor; badge.borderWidth = 1.2
            badge.shadowColor = NSColor.black.cgColor; badge.shadowOpacity = 0.25; badge.shadowRadius = 2; badge.shadowOffset = CGSize(width: 0, height: -1)
            let cfg = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold).applying(.init(paletteColors: [.white]))
            let icon = CALayer()
            icon.bounds = CGRect(x: 0, y: 0, width: 10, height: 10); icon.position = CGPoint(x: d / 2, y: d / 2)
            icon.contentsGravity = .resizeAspect
            icon.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            icon.contents = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            badge.sublayers = nil; badge.addSublayer(icon)
            l.addSublayer(badge)
            let bob = CABasicAnimation(keyPath: "transform.scale"); bob.fromValue = 1; bob.toValue = 1.15
            bob.duration = 0.9; bob.autoreverses = true; bob.repeatCount = .infinity; bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            badge.add(bob, forKey: "badgeBob")
        }
        window?.invalidateCursorRects(for: self)
    }
    override func resetCursorRects() { if sleeping { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseUp(with event: NSEvent) { if sleeping, bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
