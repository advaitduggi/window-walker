import AppKit

/// The header card, laid out like PokeBar's: the current buddy's picture on a small tile (click it to flip it to its Pokédex card, or to wake the buddy while it sleeps),
/// its name, what it is doing right now in plain words with a coloured status dot (it pulses while Claude is working; when there is something to do
/// about it, the line is a link with a chevron), a pin star (keeps this buddy in Quick Swap) and the pokéball (opens the buddy list). A button for what only you can ask for right now (End Focus, Send out) sits on the buttons' centre line, left of the pin star.
final class HeroView: NSView {
    static let height: CGFloat = 76
    private let statusLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private let statusLink = StatusLinkView()
    private let dot = NSView()
    private let ball: CircleButton
    private let pin: CircleButton
    private var nameField: NSTextField?
    private var actionView: NSView?
    private var actionKey: String?
    private let textX: CGFloat = 12 + 52 + 12
    private var textRight: CGFloat = 0
    private var pinX: CGFloat = 0
    private var enabled: Bool
    var onPicker: (() -> Void)?
    var onPin: (() -> Void)?
    /// Called when the portrait of a sleeping buddy is clicked (it wakes it); an awake buddy's portrait does nothing.
    var onPortraitTap: (() -> Void)?
    var onStatus: (() -> Void)? { didSet { statusLink.action = showingSpecies ? nil : onStatus; chevron.isHidden = showingSpecies || onStatus == nil; layoutText() } }
    private var tileView: PortraitTile?
    private var pictureLayer: CALayer? { tileView?.front }
    private var statusText = ""
    private var showingSpecies = false
    private var genus = ""
    private var statusDotColor = NSColor.clear
    private var statusPulsing = false
    /// While the buddy sleeps its portrait is dimmed with one static ring and a click on it wakes the buddy.
    func setSleeping(_ on: Bool, glow: NSColor) {
        tileView?.setSleeping(on, glow: glow)
        tileView?.setDimmed(!enabled || on, animated: false)
    }
    /// The buddy's Pokédex entry (the portrait flips to its card); nil = the portrait does nothing while awake.
    func setDex(_ e: PokedexEntry?) {
        if e != dexEntry { dexEntry = e; genus = e?.genus ?? ""; tileView?.setCard(e) }
    }
    private var dexEntry: PokedexEntry?
    private func speciesChanged(_ on: Bool) {
        showingSpecies = on && !genus.isEmpty
        statusLabel.wantsLayer = true
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || true {
            let f = CATransition(); f.type = .fade; f.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.12 : 0.2
            statusLabel.layer?.add(f, forKey: "species"); dot.layer?.add(f, forKey: "species")
        }
        applyStatus()
    }
    private func applyStatus() {
        statusLabel.stringValue = showingSpecies ? genus : statusText
        statusLabel.setAccessibilityLabel(statusLabel.stringValue)
        dot.isHidden = showingSpecies
        chevron.isHidden = showingSpecies || onStatus == nil
        statusLink.action = showingSpecies ? nil : onStatus
        layoutText()
    }

    override var isFlipped: Bool { true }

    init(width: CGFloat, name: String, status: String, statusColor: NSColor, pulsing: Bool, preview: CGImage?, on: Bool, pinned: Bool) {
        enabled = on
        var picker: (() -> Void)?, pinTap: (() -> Void)?
        ball = CircleButton(picture: pokeballIcon(side: 16), label: "Buddies: choose who walks the bar") { picker?() }
        pin = CircleButton(symbol: pinned ? "star.fill" : "star", tint: pinned ? ToggleControl.ballRed : Theme.ink, label: pinned ? "Unpin from Quick Swap" : "Pin to Quick Swap") { pinTap?() }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        picker = { [weak self] in self?.onPicker?() }
        pinTap = { [weak self] in self?.onPin?() }
        pin.setAccessibilityValue(pinned ? "pinned" : "not pinned")
        autoresizingMask = [.width]
        let inset: CGFloat = 12
        let tile = PortraitTile(frame: NSRect(x: inset, y: 12, width: 52, height: 52))
        tile.wantsLayer = true
        tile.layer?.backgroundColor = NSColor.clear.cgColor
        tile.onTap = { [weak self] in self?.onPortraitTap?() }
        tile.onFlip = { [weak self] on in self?.speciesChanged(on) }
        tileView = tile
        tile.front.contents = preview
        addSubview(tile)

        // The pin star and the pokéball at the top right, 8 pt apart.
        let s = CircleButton.size
        var x = width - inset - s * 2 - 8
        for b in [pin, ball] {
            b.frame.origin = NSPoint(x: x, y: 24)   // centred on the portrait (its centre is y 38)
            b.autoresizingMask = [.minXMargin]
            addSubview(b)
            x += s + 8
        }
        textRight = width - inset - s * 2 - 8 - 8
        pinX = width - inset - s * 2 - 8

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

    /// Text takes what the buttons and the action button leave: it ends before the leftmost button and never runs under one.
    private func layoutText() {
        var right = textRight
        if let v = actionView {   // on the buttons' centre line, 8 pt left of the pin star
            v.frame.origin = NSPoint(x: pinX - 8 - v.frame.width, y: 38 - v.frame.height / 2)
            right = v.frame.minX - 8
        }
        nameField?.frame = NSRect(x: textX, y: 15, width: max(right - textX, 20), height: 22)
        dot.frame = NSRect(x: textX, y: 46, width: 7, height: 7)
        let hasChev = onStatus != nil && !showingSpecies
        let chevW: CGFloat = hasChev ? 12 : 0
        let x0 = showingSpecies ? textX : textX + 13
        statusLabel.sizeToFit()
        let textW = min(statusLabel.frame.width, right - x0 - chevW)
        statusLabel.frame = NSRect(x: x0, y: 41, width: max(textW, 20), height: 16)
        chevron.frame = NSRect(x: statusLabel.frame.maxX + 3, y: 43, width: 10, height: 12)
        statusLink.frame = NSRect(x: textX, y: 38, width: statusLabel.frame.maxX + chevW - textX + 4, height: 22)
        window?.invalidateCursorRects(for: statusLink)
    }

    override func draw(_ dirtyRect: NSRect) { Theme.paintCard(in: bounds, fill: Theme.headerFill, stroke: Theme.headerStroke) }

    /// The buddy's face (its portrait for what it is going through right now), cross faded.
    func setPicture(_ image: CGImage?) {
        guard let image, let l = pictureLayer else { return }
        if (l.contents as AnyObject?) === image { return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let f = CATransition(); f.type = .fade; f.duration = 0.18
            l.add(f, forKey: "face")
        }
        l.contents = image
    }

    func setStatus(_ text: String, color: NSColor, pulsing: Bool) {
        statusText = text
        dot.layer?.backgroundColor = color.cgColor
        dot.layer?.removeAnimation(forKey: "pulse")
        if pulsing {   // alive while Claude works; only runs while the panel is open
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.25; a.duration = 0.8; a.autoreverses = true; a.repeatCount = .infinity
            dot.layer?.add(a, forKey: "pulse")
        }
        applyStatus()
    }

    /// While the buddy rests in its ball the portrait is faded and desaturated.
    func setOn(_ on: Bool) {
        enabled = on
        tileView?.setDimmed(!on || (tileView?.sleeping ?? false), animated: false)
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
/// The portrait tile. Front = the picture; back = a Pokédex card (number and types on a wash of the type's colour). A click flips it (awake, with an
/// entry) or wakes the buddy (asleep). The flip is one 0.32 s rotation about the vertical axis made of one-shot keyframe animations; with Reduce Motion
/// it is a 0.12 s cross-fade. Asleep the tile is dimmed and grey with one static hairline ring; a wake disc fades in on hover.
final class PortraitTile: NSView {
    var onTap: (() -> Void)?          // the buddy was asleep and the tile was clicked
    var onFlip: ((Bool) -> Void)?     // the card showed or hid
    private(set) var sleeping = false
    private(set) var showingCard = false
    private(set) var hasCard = false
    private var cardWork: DispatchWorkItem?
    private var hover = false
    private let host = CALayer()
    let front = CALayer()
    private let back = CALayer()
    private let ring = CAShapeLayer()
    private let disc = CALayer()
    private var dimmed = false
    override var isFlipped: Bool { true }
    private var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        host.frame = bounds
        var persp = CATransform3DIdentity; persp.m34 = -1 / 260
        host.sublayerTransform = persp
        layer?.addSublayer(host)
        // Every change here is made by an explicit animation (flip keyframes, fades): the implicit 0.25 s one Core Animation adds on top would cross-fade the two faces.
        let none: [String: CAAction] = ["opacity": NSNull(), "transform": NSNull(), "contents": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull()]
        for l in [front, back, ring, disc] { l.actions = none }
        for l in [front, back] { l.frame = host.bounds; l.cornerRadius = 8; l.cornerCurve = .continuous; l.masksToBounds = true; host.addSublayer(l) }
        front.contentsGravity = .resizeAspect; front.magnificationFilter = .nearest
        front.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        back.opacity = 0; back.borderWidth = 1; back.borderColor = Theme.cardStroke.cgColor
        ring.frame = bounds; ring.fillColor = nil; ring.lineWidth = 1.5; ring.opacity = 0
        ring.path = CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 8, cornerHeight: 8, transform: nil)
        layer?.addSublayer(ring)
        disc.bounds = CGRect(x: 0, y: 0, width: 22, height: 22); disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        disc.cornerRadius = 11; disc.backgroundColor = Theme.plum.withAlphaComponent(0.55).cgColor; disc.opacity = 0
        let g = CALayer(); g.bounds = CGRect(x: 0, y: 0, width: 13, height: 13); g.position = CGPoint(x: 11, y: 11); g.contentsGravity = .resizeAspect
        g.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        g.contents = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .bold).applying(.init(paletteColors: [.white])))
        disc.addSublayer(g)
        layer?.addSublayer(disc)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); refreshAccessibility()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { cardWork?.cancel() }

    // MARK: Pokédex card

    /// The buddy's Pokédex entry (nil = no card). A new buddy always shows its front.
    func setCard(_ e: PokedexEntry?) {
        cardWork?.cancel()
        let was = showingCard
        showingCard = false
        front.removeAllAnimations(); back.removeAllAnimations(); host.removeAllAnimations()
        front.opacity = 1; back.opacity = 0; host.transform = CATransform3DIdentity
        hasCard = e != nil
        back.sublayers = nil
        if let e { buildBack(e) }
        if was { onFlip?(false) }
        refreshAccessibility(entry: e)
        window?.invalidateCursorRects(for: self)
    }
    private var entry: PokedexEntry?
    private func buildBack(_ e: PokedexEntry) {
        entry = e
        let c = Pokedex.color(forType: e.types.first ?? "normal")
        back.backgroundColor = c.withAlphaComponent(0.28).cgColor
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let num = CATextLayer(); num.string = NSAttributedString(string: "#\(e.id)", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: Theme.ink])
        num.alignmentMode = .center; num.contentsScale = scale
        let types = Array(e.types.prefix(2))
        let pillH: CGFloat = 13, gap: CGFloat = 3, numH: CGFloat = 15
        let total = numH + CGFloat(types.count) * (pillH + gap)
        var y = (bounds.height - total) / 2
        num.frame = CGRect(x: 0, y: y, width: bounds.width, height: numH); y += numH + gap
        back.addSublayer(num)
        for ty in types {
            let img = typePill(ty, height: pillH)
            let w = min(img.size.width, bounds.width - 6)
            let l = CALayer(); l.frame = CGRect(x: (bounds.width - w) / 2, y: y, width: w, height: pillH)
            l.contentsGravity = .resizeAspect; l.contentsScale = scale
            l.contents = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
            back.addSublayer(l); y += pillH + gap
        }
    }
    private func refreshAccessibility(entry e: PokedexEntry? = nil) {
        let en = e ?? entry
        if sleeping { setAccessibilityLabel("Buddy portrait: click to wake up"); setAccessibilityValue(nil); toolTip = "Wake up"; return }
        guard hasCard, let en else { setAccessibilityLabel("Buddy portrait"); setAccessibilityValue(nil); toolTip = nil; return }
        setAccessibilityLabel(showingCard ? "Back to portrait" : "Show Pokédex card")
        toolTip = showingCard ? "Back to portrait" : "Show Pokédex card"
        setAccessibilityValue(showingCard ? "\(en.name), number \(en.id), \(en.types.map { $0.capitalized }.joined(separator: ", ")), \(en.genus)" : nil)
    }

    /// Flips to the card or back. One 0.32 s rotation (front and back swap at the halfway point), or a 0.12 s cross-fade with Reduce Motion.
    func flip(to show: Bool) {
        guard hasCard, show != showingCard, !sleeping else { return }
        cardWork?.cancel()
        showingCard = show
        let fromFront: Float = show ? 1 : 0
        if reduce {
            for (l, from) in [(front, fromFront), (back, 1 - fromFront)] {
                let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = from; a.toValue = 1 - from; a.duration = 0.12; l.add(a, forKey: "flip")
            }
        } else {
            let r = { (a: CGFloat) -> CATransform3D in CATransform3DMakeRotation(a, 0, 1, 0) }
            let k = CAKeyframeAnimation(keyPath: "transform")
            k.values = [r(0), r(.pi / 2), r(-.pi / 2), r(0)].map { NSValue(caTransform3D: $0) }
            k.keyTimes = [0, 0.5, 0.5, 1]
            k.timingFunctions = [CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeOut)]
            k.duration = 0.32
            host.add(k, forKey: "flip")
            for (l, from) in [(front, fromFront), (back, 1 - fromFront)] {
                let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [from, from, 1 - from, 1 - from]; o.keyTimes = [0, 0.5, 0.5, 1]; o.calculationMode = .discrete; o.duration = 0.32
                l.add(o, forKey: "flip")
            }
        }
        front.opacity = show ? 0 : 1; back.opacity = show ? 1 : 0
        refreshAccessibility()
        onFlip?(show)
        if show {   // flips back by itself after 6 s (one one-shot work item)
            let w = DispatchWorkItem { [weak self] in self?.flip(to: false) }
            cardWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
        }
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Sleep look

    /// Dim and grey the picture (asleep, or resting in its ball); animated when asked.
    func setDimmed(_ on: Bool, animated: Bool) {
        guard on != dimmed else { return }
        dimmed = on
        let anim = animated && !reduce
        let f = CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: on ? 0 : 1])
        f?.name = "sat"
        let target: CGFloat = on ? 0.6 : 1
        if anim {
            let from = alphaValue
            front.filters = f.map { [$0] }
            let s = CABasicAnimation(keyPath: "filters.sat.inputSaturation"); s.fromValue = on ? 1 : 0; s.toValue = on ? 0 : 1; s.duration = 0.25
            s.timingFunction = CAMediaTimingFunction(name: .easeOut)
            front.add(s, forKey: "sat")
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.25; c.timingFunction = CAMediaTimingFunction(name: .easeOut); self.animator().alphaValue = target }
            _ = from
        } else { front.filters = on ? f.map { [$0] } : nil; alphaValue = target }
        if !on { front.filters = nil }
    }

    func setSleeping(_ on: Bool, glow: NSColor) {
        ring.strokeColor = glow.withAlphaComponent(0.45).cgColor
        guard on != sleeping else { return }
        if on { cardWork?.cancel(); if showingCard { flip(to: false) } }
        sleeping = on
        ring.opacity = on ? 1 : 0
        if !on { disc.opacity = 0 }
        refreshAccessibility()
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Mouse

    private func setDisc(_ show: Bool) {
        let to: Float = show ? 1 : 0
        if !reduce { let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = disc.presentation()?.opacity ?? disc.opacity; a.toValue = to; a.duration = 0.12; disc.add(a, forKey: "fade") }
        disc.opacity = to
    }
    override func mouseEntered(with event: NSEvent) { hover = true; if sleeping { setDisc(true) } }
    override func mouseExited(with event: NSEvent) { hover = false; if sleeping { setDisc(false) } }
    override func resetCursorRects() { if sleeping || hasCard { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if sleeping {
            // One smooth step: the dimming, the ring and the disc ease away, then the wake path runs.
            sleeping = false
            setDimmed(false, animated: true)
            if !reduce { let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 1; a.toValue = 0; a.duration = 0.25; ring.add(a, forKey: "off") }
            ring.opacity = 0
            setDisc(false)
            refreshAccessibility()
            window?.invalidateCursorRects(for: self)
            onTap?()
        } else if hasCard { flip(to: !showingCard) }
    }
    override func accessibilityPerformPress() -> Bool {
        if sleeping || hasCard { mouseUpAction(); return true }
        return false
    }
    private func mouseUpAction() { if sleeping { sleeping = false; setDimmed(false, animated: true); ring.opacity = 0; setDisc(false); onTap?() } else { flip(to: !showingCard) } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
