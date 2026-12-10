import AppKit

/// The panel's look, taken from PokeBar: a cream "paper" gradient, translucent white cards edged with a thin plum line, round
/// icon buttons. It is a fixed light look (like PokeBar's), so the panel always draws in the light appearance.
enum Theme {
    static let creamTop = NSColor(srgbRed: 0.95, green: 0.94, blue: 0.88, alpha: 1)
    static let creamBottom = NSColor(srgbRed: 0.90, green: 0.89, blue: 0.82, alpha: 1)
    static let plum = NSColor(srgbRed: 0.44, green: 0.30, blue: 0.42, alpha: 1)
    static let inkSoft = NSColor(srgbRed: 0.17, green: 0.14, blue: 0.19, alpha: 0.62)
    static let inkFaint = NSColor(srgbRed: 0.17, green: 0.14, blue: 0.19, alpha: 0.38)
    static let ink = NSColor(srgbRed: 0.17, green: 0.14, blue: 0.19, alpha: 0.82)   // glyphs on the cream (fixed: it is a light look)

    static let radius: CGFloat = 10
    static let pad: CGFloat = 14       // the cream margin around the cards
    static let gap: CGFloat = 12       // between cards

    static var cardFill: NSColor { NSColor.white.withAlphaComponent(0.30) }
    static var headerFill: NSColor { NSColor.white.withAlphaComponent(0.34) }
    static var cardStroke: NSColor { plum.withAlphaComponent(0.14) }
    static var headerStroke: NSColor { plum.withAlphaComponent(0.18) }
    static var buttonFill: NSColor { NSColor.white.withAlphaComponent(0.38) }

    static let light = NSAppearance(named: .aqua)

    /// The cream gradient behind everything.
    static func paintPaper(in rect: NSRect) {
        NSGradient(starting: creamTop, ending: creamBottom)?.draw(in: rect, angle: -90)
    }

    /// A rounded translucent card (fill + hairline) in `rect`.
    static func paintCard(in rect: NSRect, fill: NSColor = cardFill, stroke: NSColor = cardStroke, radius: CGFloat = Theme.radius) {
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// A plain card: fills its bounds with the translucent white and the plum hairline. Other views sit on top of it.
class PanelCard: NSView {
    var fill = Theme.cardFill { didSet { needsDisplay = true } }
    var stroke = Theme.cardStroke { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { Theme.paintCard(in: bounds, fill: fill, stroke: stroke) }
}

/// The round 28 pt icon button of PokeBar's header (pin star, pokéball, gear). Pressed darkens a little; it takes keyboard focus and Return activates it.
final class CircleButton: NSView {
    static let size: CGFloat = 28
    var onTap: () -> Void
    private let imageView = NSImageView()
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    var tint: NSColor { didSet { render() } }
    private var symbol: String?
    private let picture: NSImage?

    override var isFlipped: Bool { true }

    init(symbol: String? = nil, picture: NSImage? = nil, tint: NSColor = Theme.ink, label: String, onTap: @escaping () -> Void) {
        self.symbol = symbol; self.picture = picture; self.tint = tint; self.onTap = onTap
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        imageView.frame = bounds
        imageView.imageScaling = .scaleNone
        addSubview(imageView)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        toolTip = label
        render()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Changes the symbol and its colour (the pin star).
    func setSymbol(_ name: String, tint: NSColor) { symbol = name; self.tint = tint }

    private func render() {
        if let picture { imageView.image = picture; return }
        imageView.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .bold).applying(.init(paletteColors: [tint]))) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        if window?.firstResponder === self { let f = NSBezierPath(ovalIn: bounds.insetBy(dx: -1.5, dy: -1.5)); NSColor.keyboardFocusIndicatorColor.setStroke(); f.lineWidth = 2; f.stroke() }
        (hover ? NSColor.white.withAlphaComponent(0.6) : Theme.buttonFill).blended(withFraction: pressed ? 0.06 : 0, of: .black)?.setFill()
        NSBezierPath(ovalIn: r).fill()
        Theme.headerStroke.setStroke()
        let ring = NSBezierPath(ovalIn: r)
        ring.lineWidth = 1
        ring.stroke()
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) { let inside = bounds.contains(convert(event.locationInWindow, from: nil)); pressed = false; if inside { onTap() } }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func keyDown(with event: NSEvent) { if [36, 49, 76].contains(event.keyCode) { onTap() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
}
