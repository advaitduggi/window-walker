import AppKit

/// The card at the top of the menu: the current sprite on a soft tile, its name, what it is doing right now in plain words
/// with a coloured status dot (it pulses while Claude is working), and the one big switch that shows or hides it. The card is
/// a neutral system-fill panel with continuous corners and a hairline, like a grouped row in System Settings.
final class HeroView: NSView {
    private let statusLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let toggle: ToggleControl
    var onToggle: ((Bool) -> Void)? { didSet { toggle.onChange = onToggle } }

    init(width: CGFloat, name: String, status: String, statusColor: NSColor, pulsing: Bool, preview: CGImage?, on: Bool) {
        toggle = ToggleControl(on: on)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 96))
        autoresizingMask = [.width]
        let inset: CGFloat = 18
        let tile = NSView(frame: NSRect(x: inset, y: 20, width: 56, height: 56))
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 14
        tile.layer?.cornerCurve = .continuous
        tile.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.92).cgColor
        tile.layer?.shadowColor = NSColor.black.cgColor
        tile.layer?.shadowOpacity = 0.18
        tile.layer?.shadowRadius = 4
        tile.layer?.shadowOffset = CGSize(width: 0, height: -1)
        let picture = NSImageView(frame: tile.bounds.insetBy(dx: 5, dy: 5))
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.image = preview.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        tile.addSubview(picture)
        addSubview(tile)

        let textX = inset + 56 + 14
        let textWidth = width - textX - inset - ToggleControl.size.width - 12
        let nameLabel = NSTextField(labelWithString: name)
        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.frame = NSRect(x: textX, y: 50, width: textWidth, height: 22)
        dot.wantsLayer = true
        dot.frame = NSRect(x: textX, y: 31, width: 8, height: 8)
        dot.layer?.cornerRadius = 4
        statusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.frame = NSRect(x: textX + 14, y: 26, width: textWidth - 14, height: 16)
        [nameLabel, dot, statusLabel].forEach(addSubview)
        toggle.frame.origin = NSPoint(x: width - inset - ToggleControl.size.width, y: (96 - ToggleControl.size.height) / 2)
        toggle.autoresizingMask = [.minXMargin]
        addSubview(toggle)
        setStatus(status, color: statusColor, pulsing: pulsing)
        setAccessibilityLabel("Show sprite")
        toolTip = "Turn the sprite on or off"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 10, dy: 6)
        let card = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)   // (continuous curve is close enough at this size)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.10).setFill()
        card.fill()
        NSGraphicsContext.saveGraphicsState()
        card.addClip()
        // A faint Pokéball peeking in from the right, behind the switch: the one touch of personality.
        pokeballIcon(side: 110).draw(in: NSRect(x: rect.maxX - 92, y: rect.minY - 22, width: 110, height: 110), from: .zero, operation: .sourceOver, fraction: 0.05)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        card.lineWidth = 0.5
        card.stroke()
    }

    func setStatus(_ text: String, color: NSColor, pulsing: Bool) {
        statusLabel.stringValue = text
        dot.layer?.backgroundColor = color.cgColor
        dot.layer?.removeAnimation(forKey: "pulse")
        if pulsing {   // alive while Claude works; only runs while the menu is open
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.25; a.duration = 0.8; a.autoreverses = true; a.repeatCount = .infinity
            dot.layer?.add(a, forKey: "pulse")
        }
    }

    func setOn(_ on: Bool) { toggle.setOn(on) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
