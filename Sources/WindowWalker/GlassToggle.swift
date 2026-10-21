import AppKit

/// Liquid-glass style toggle: an always-green glowing track (independent of window active state, which
/// menus never have, so it is green like a native switch) and a glass-lens knob that overhangs it.
/// The lens is drawn with layers: a white refraction ring around a clear middle. `NSSwitch` draws gray
/// in menus and `NSGlassEffectView` renders opaque white there, so neither is used. All motion is Core
/// Animation, which keeps running while the menu is tracking.
final class GlassPill: NSView {
    static let size = NSSize(width: 44, height: 25)
    private static let trackRect = CGRect(x: 3, y: 4, width: 38, height: 17)
    private static let knobSize = CGSize(width: 35, height: 23)

    private let track = CAGradientLayer()
    private let knobHost = NSView(frame: NSRect(origin: .zero, size: knobSize))
    private let rim = CAShapeLayer()
    private(set) var isOn: Bool

    private let onColors = [NSColor(red: 0.00, green: 0.76, blue: 0.25, alpha: 1).cgColor,
                            NSColor(red: 0.10, green: 0.83, blue: 0.37, alpha: 1).cgColor]
    private let offColors = [NSColor(white: 0.60, alpha: 0.45).cgColor, NSColor(white: 0.66, alpha: 0.45).cgColor]
    private let onRim = NSColor(red: 0.00, green: 0.55, blue: 0.20, alpha: 0.85).cgColor
    private let offRim = NSColor(white: 0.45, alpha: 0.55).cgColor
    private let glow = NSColor(red: 0.1, green: 0.85, blue: 0.4, alpha: 1).cgColor

    init(isOn: Bool) {
        self.isOn = isOn
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        guard let root = layer else { return }

        track.frame = Self.trackRect
        track.cornerRadius = Self.trackRect.height / 2
        track.startPoint = CGPoint(x: 0, y: 1)
        track.endPoint = CGPoint(x: 1, y: 0)
        track.shadowColor = glow
        track.shadowRadius = 8
        track.shadowOffset = .zero
        root.addSublayer(track)

        // Knob: a drawn glass lens (clear middle so the green track shows through).
        knobHost.wantsLayer = true
        let k = Self.knobSize
        let bounds = CGRect(origin: .zero, size: k)
        let deco = NSView(frame: bounds)
        deco.wantsLayer = true
        guard let d = deco.layer else { return }
        d.shadowColor = NSColor.black.cgColor
        d.shadowOpacity = 0.22
        d.shadowRadius = 3
        d.shadowOffset = CGSize(width: 0, height: -1.5)

        let body = CALayer()
        body.frame = bounds
        body.cornerRadius = k.height / 2
        body.backgroundColor = NSColor(white: 1, alpha: 0.10).cgColor
        d.addSublayer(body)

        let inner = bounds.insetBy(dx: 4.2, dy: 3.4)
        let ringPath = CGMutablePath()
        ringPath.addPath(Self.capsule(bounds))
        ringPath.addPath(Self.capsule(inner))
        let ringMask = CAShapeLayer()
        ringMask.frame = bounds
        ringMask.path = ringPath
        ringMask.fillRule = .evenOdd
        let ring = CAGradientLayer()
        ring.frame = bounds
        ring.colors = [NSColor(white: 1, alpha: 0.95).cgColor, NSColor(white: 1, alpha: 0.55).cgColor, NSColor(white: 1, alpha: 0.85).cgColor]
        ring.locations = [0, 0.5, 1]
        ring.mask = ringMask
        d.addSublayer(ring)

        let innerEdge = CAShapeLayer()
        innerEdge.path = Self.capsule(inner)
        innerEdge.fillColor = nil
        innerEdge.strokeColor = NSColor(white: 0.2, alpha: 0.12).cgColor
        innerEdge.lineWidth = 0.6
        d.addSublayer(innerEdge)

        rim.path = Self.capsule(bounds.insetBy(dx: 0.4, dy: 0.4))
        rim.fillColor = nil
        rim.lineWidth = 0.5
        d.addSublayer(rim)
        knobHost.addSubview(deco)

        addSubview(knobHost)
        apply(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func capsule(_ r: CGRect) -> CGPath {
        CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil)
    }

    private func knobOriginX() -> CGFloat { isOn ? Self.size.width - Self.knobSize.width : 0 }

    private func apply(animated: Bool) {
        let colors = isOn ? onColors : offColors
        let rimColor = isOn ? onRim : offRim
        let glowOpacity: Float = isOn ? 0.6 : 0

        let hostLayer = knobHost.layer
        let fromX = hostLayer?.presentation()?.position.x ?? hostLayer?.position.x ?? 0
        let fromColors = track.presentation()?.colors ?? track.colors
        let fromGlow = track.presentation()?.shadowOpacity ?? track.shadowOpacity
        let fromRim = rim.presentation()?.strokeColor ?? rim.strokeColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knobHost.frame.origin = NSPoint(x: knobOriginX(), y: (Self.size.height - Self.knobSize.height) / 2)
        track.colors = colors
        track.shadowOpacity = glowOpacity
        rim.strokeColor = rimColor
        CATransaction.commit()
        guard animated, let hostLayer else { return }

        let slide = CASpringAnimation(keyPath: "position.x")
        slide.fromValue = fromX
        slide.toValue = hostLayer.position.x
        slide.mass = 0.6; slide.stiffness = 260; slide.damping = 17
        slide.duration = slide.settlingDuration
        hostLayer.add(slide, forKey: "slide")

        let c = CABasicAnimation(keyPath: "colors")
        c.fromValue = fromColors; c.toValue = colors; c.duration = 0.22
        track.add(c, forKey: "colors")
        let g = CABasicAnimation(keyPath: "shadowOpacity")
        g.fromValue = fromGlow; g.toValue = glowOpacity; g.duration = 0.22
        track.add(g, forKey: "glow")
        let r = CABasicAnimation(keyPath: "strokeColor")
        r.fromValue = fromRim; r.toValue = rimColor; r.duration = 0.22
        rim.add(r, forKey: "rim")
    }

    func setOn(_ on: Bool) { isOn = on; apply(animated: true) }
}

/// Menu row: title on the left, glass toggle on the right. Clicking anywhere on the row toggles it.
final class ToggleRowView: NSView {
    private let pill: GlassPill
    private let onChange: (Bool) -> Void

    init(title: String, width: CGFloat, isOn: Bool, onChange: @escaping (Bool) -> Void) {
        pill = GlassPill(isOn: isOn)
        self.onChange = onChange
        let height: CGFloat = 32
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        autoresizingMask = [.width]
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 13)
        label.frame = NSRect(x: 14, y: (height - 17) / 2, width: width - 80, height: 17)
        addSubview(label)
        pill.frame.origin = NSPoint(x: width - 14 - GlassPill.size.width, y: (height - GlassPill.size.height) / 2)
        pill.autoresizingMask = [.minXMargin]
        addSubview(pill)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseUp(with event: NSEvent) {
        pill.setOn(!pill.isOn)
        onChange(pill.isOn)
    }
}
