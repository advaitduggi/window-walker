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

/// The round 28 pt icon button of PokeBar's header (pokéball, gear, power).
final class CircleButton: NSView {
    static let size: CGFloat = 28
    var onTap: () -> Void
    private let imageView = NSImageView()
    private var hover = false { didSet { needsDisplay = true } }
    var tint: NSColor { didSet { render() } }
    private let symbol: String?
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

    private func render() {
        if let picture { imageView.image = picture; return }
        imageView.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .bold).applying(.init(paletteColors: [tint]))) }
    }

    /// Spins the picture (the pokéball while the picker is open): one render-server animation, removed when it stops.
    func spin(_ on: Bool) {
        imageView.wantsLayer = true
        guard let layer = imageView.layer else { return }
        layer.removeAnimation(forKey: "spin")
        guard on else { return }
        // Rotate about the picture's own centre with a transform, whatever anchor point AppKit gave the layer (it resets a changed anchor on layout,
        // which made the ball orbit its corner instead of spinning in place).
        let off = CGPoint(x: layer.bounds.width / 2 - layer.anchorPoint.x * layer.bounds.width, y: layer.bounds.height / 2 - layer.anchorPoint.y * layer.bounds.height)
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = (0...8).map { i -> NSValue in
            var t = CATransform3DMakeTranslation(off.x, off.y, 0)
            t = CATransform3DRotate(t, -CGFloat(i) / 8 * 2 * .pi, 0, 0, 1)
            t = CATransform3DTranslate(t, -off.x, -off.y, 0)
            return NSValue(caTransform3D: t)
        }
        a.calculationMode = .linear
        a.duration = 2.4; a.repeatCount = .infinity
        layer.add(a, forKey: "spin")
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        (hover ? NSColor.white.withAlphaComponent(0.6) : Theme.buttonFill).setFill()
        NSBezierPath(ovalIn: r).fill()
        Theme.headerStroke.setStroke()
        let ring = NSBezierPath(ovalIn: r)
        ring.lineWidth = 1
        ring.stroke()
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
}
