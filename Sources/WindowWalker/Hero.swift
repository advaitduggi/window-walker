import AppKit

/// The header card, laid out like PokeBar's: the current buddy's picture on a small tile (click it to open the studio on this buddy, or to wake it),
/// its name, what it is doing right now in plain words with a coloured status dot (it pulses while Claude is working; when there is something to do
/// about it, the line is a link with a chevron), a pin star (keeps this buddy in Quick Swap), the pokéball (opens the buddy list) and the gear
/// (opens the studio and settings). A button for what only you can ask for right now (End Focus, Send out) sits at the bottom right.
final class HeroView: NSView {
    static let height: CGFloat = 76
    private let statusLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private let statusLink = StatusLinkView()
    private let dot = NSView()
    private let ball: CircleButton
    private let gear: CircleButton
    private let pin: CircleButton
    private var nameField: NSTextField?
    private var actionView: NSView?
    private var actionKey: String?
    private let textX: CGFloat = 12 + 52 + 12
    private var textRight: CGFloat = 0
    private var enabled: Bool
    var onPicker: (() -> Void)?
    var onSettings: (() -> Void)?
    var onPin: (() -> Void)?
    var onPortraitTap: (() -> Void)?
    var onStatus: (() -> Void)? { didSet { statusLink.action = onStatus; chevron.isHidden = onStatus == nil; layoutText() } }
    private var tileView: PortraitTile?
    private var pictureView: NSView?
    /// While the buddy sleeps its portrait carries a very faint glow in its type's colour and a click on it wakes the buddy.
    func setSleeping(_ on: Bool, glow: NSColor) { tileView?.setSleeping(on, glow: glow) }

    override var isFlipped: Bool { true }

    init(width: CGFloat, name: String, status: String, statusColor: NSColor, pulsing: Bool, preview: CGImage?, on: Bool, pinned: Bool) {
        enabled = on
        var picker: (() -> Void)?, settings: (() -> Void)?, pinTap: (() -> Void)?
        ball = CircleButton(picture: pokeballIcon(side: 16), label: "Buddies: choose who walks the bar") { picker?() }
        gear = CircleButton(symbol: "gearshape.fill", label: "Studio and settings") { settings?() }
        pin = CircleButton(symbol: pinned ? "star.fill" : "star", tint: pinned ? ToggleControl.ballRed : Theme.ink, label: pinned ? "Unpin from Quick Swap" : "Pin to Quick Swap") { pinTap?() }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        picker = { [weak self] in self?.onPicker?() }
        settings = { [weak self] in self?.onSettings?() }
        pinTap = { [weak self] in self?.onPin?() }
        pin.setAccessibilityValue(pinned ? "pinned" : "not pinned")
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
        picture.layer?.contentsGravity = .resizeAspect
        picture.layer?.magnificationFilter = .nearest
        pictureView = picture
        tile.addSubview(picture)
        addSubview(tile)

        // Two round buttons and the pin star at the top right, 8 pt apart.
        let s = CircleButton.size
        var x = width - inset - s * 3 - 16
        for b in [pin, ball, gear] {
            b.frame.origin = NSPoint(x: x, y: 12)
            b.autoresizingMask = [.minXMargin]
            addSubview(b)
            x += s + 8
        }
        textRight = width - inset - s * 3 - 16 - 8

        let nameLabel = NSTextField(labelWithString: name)
        nameLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        nameLabel.textColor = Theme.ink
        nameLabel.lineBreakMode = .byTruncatingTail
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        statusLabel.font = .systemFont(ofSize: 13, weight: .regular)
        statusLabel.textColor = Theme.inkSoft
        statusLabel.lineBreakMode = .byTruncatingTail
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold).applying(.init(paletteColors: [Theme.inkFaint])))
        chevron.isHidden = true
        [nameLabel, dot, statusLabel, chevron, statusLink].forEach(addSubview)
        nameField = nameLabel
        setStatus(status, color: statusColor, pulsing: pulsing)
        setOn(on)
        layoutText()
        setAccessibilityLabel("Buddy")
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Text takes what the buttons and the action button leave.
    private func layoutText() {
        let actionW = actionView?.frame.width ?? 0
        let nameW = textRight - textX
        nameField?.frame = NSRect(x: textX, y: 15, width: nameW, height: 22)
        dot.frame = NSRect(x: textX, y: 46, width: 7, height: 7)
        let right = actionW > 0 ? bounds.width - 12 - actionW - 8 : textRight + CircleButton.size * 3 + 16
        let chevW: CGFloat = onStatus == nil ? 0 : 12
        statusLabel.sizeToFit()
        let textW = min(statusLabel.frame.width, right - (textX + 13) - chevW)
        statusLabel.frame = NSRect(x: textX + 13, y: 41, width: max(textW, 20), height: 16)
        chevron.frame = NSRect(x: statusLabel.frame.maxX + 3, y: 43, width: 10, height: 12)
        statusLink.frame = NSRect(x: textX, y: 38, width: statusLabel.frame.maxX + chevW - textX + 4, height: 22)
        window?.invalidateCursorRects(for: statusLink)
    }

    override func draw(_ dirtyRect: NSRect) { Theme.paintCard(in: bounds, fill: Theme.headerFill, stroke: Theme.headerStroke) }

    /// The buddy's face (its portrait for what it is going through right now), cross faded.
    func setPicture(_ image: CGImage?) {
        guard let image, let l = pictureView?.layer else { return }
        if (l.contents as AnyObject?) === image { return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let f = CATransition(); f.type = .fade; f.duration = 0.18
            l.add(f, forKey: "face")
        }
        l.contents = image
    }

    func setStatus(_ text: String, color: NSColor, pulsing: Bool) {
        statusLabel.stringValue = text
        statusLabel.setAccessibilityLabel(text)
        dot.layer?.backgroundColor = color.cgColor
        dot.layer?.removeAnimation(forKey: "pulse")
        if pulsing {   // alive while Claude works; only runs while the panel is open
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.25; a.duration = 0.8; a.autoreverses = true; a.repeatCount = .infinity
            dot.layer?.add(a, forKey: "pulse")
        }
        layoutText()
    }

    /// While the buddy rests in its ball the portrait is faded and desaturated.
    func setOn(_ on: Bool) {
        enabled = on
        tileView?.alphaValue = on ? 1 : 0.6
        pictureView?.layer?.filters = on ? nil : CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: 0]).map { [$0] }
    }

    /// The pin star: filled when this buddy is in Quick Swap.
    func setPinned(_ pinned: Bool) {
        pin.setSymbol(pinned ? "star.fill" : "star", tint: pinned ? ToggleControl.ballRed : Theme.ink)
        pin.toolTip = pinned ? "Unpin from Quick Swap" : "Pin to Quick Swap"
        pin.setAccessibilityLabel(pin.toolTip ?? "")
        pin.setAccessibilityValue(pinned ? "pinned" : "not pinned")
    }

    /// The button for something only you can ask for right now (End Focus; Send out while the buddy rests): bottom right. `nil` removes it.
    func setAction(symbol: String?, label: String, tint: NSColor, pill: Bool = false, onTap: @escaping () -> Void) {
        let key = symbol.map { "\($0)|\(label)|\(pill)" }
        guard key != actionKey else { return }
        actionKey = key
        actionView?.removeFromSuperview(); actionView = nil
        if let symbol {
            let v: NSView
            if pill { v = PillButton(title: label, symbol: symbol, tint: tint, onTap: onTap) }
            else { let b = CircleButton(symbol: symbol, tint: tint, label: label, onTap: onTap); b.toolTip = label; v = b }
            v.frame.origin = NSPoint(x: bounds.width - 12 - v.frame.width, y: Self.height - 12 - v.frame.height)
            v.autoresizingMask = [.minXMargin]
            addSubview(v)
            actionView = v
        }
        layoutText()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The status line's click target: a pointing hand and a click, only while it has an action.
final class StatusLinkView: NSView {
    var action: (() -> Void)? { didSet { window?.invalidateCursorRects(for: self); setAccessibilityElement(action != nil); setAccessibilityRole(.link) } }
    override var isFlipped: Bool { true }
    override func resetCursorRects() { if action != nil { addCursorRect(bounds, cursor: .pointingHand) } }
    override func hitTest(_ point: NSPoint) -> NSView? { action == nil ? nil : super.hitTest(point) }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { action?(); return true }
}

/// A small primary pill (Send out): Pokéball red with white text, 28 pt high like the round buttons.
final class PillButton: NSView {
    private let title: String, symbol: String?, tint: NSColor, onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    init(title: String, symbol: String?, tint: NSColor, onTap: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.tint = tint; self.onTap = onTap
        let w = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width
        super.init(frame: NSRect(x: 0, y: 0, width: ceil(w) + 38, height: CircleButton.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
        toolTip = title
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shade: CGFloat = pressed ? 0.06 : 0
        (tint.blended(withFraction: shade, of: .black) ?? tint).withAlphaComponent(hover ? 1 : 0.92).setFill()
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        var x: CGFloat = 12
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .bold).applying(.init(paletteColors: [.white]))) {
            img.draw(in: NSRect(x: x, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height)); x += img.size.width + 5
        }
        NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]).draw(at: NSPoint(x: x, y: (bounds.height - 15) / 2))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) { let inside = bounds.contains(convert(event.locationInWindow, from: nil)); pressed = false; if inside { onTap() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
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
        toolTip = on ? "Wake up" : "Open in the studio"
        setAccessibilityLabel(on ? "Buddy portrait: click to wake up" : "Buddy portrait: open in the studio")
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
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
