import AppKit

/// Pill-shaped toggle. Uses Liquid Glass (`NSGlassEffectView`) on macOS 26+, frosted glass before that.
final class GlassPill: NSView {
    static let size = NSSize(width: 46, height: 28)
    private let knob = CALayer()
    private let tint = CALayer()
    private var glass: NSView?
    private(set) var isOn: Bool

    init(isOn: Bool) {
        self.isOn = isOn
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true

        let radius = Self.size.height / 2
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: bounds)
            g.cornerRadius = radius
            g.style = .regular
            glass = g
        } else {
            let v = NSVisualEffectView(frame: bounds)
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            v.wantsLayer = true
            v.layer?.cornerRadius = radius
            v.layer?.masksToBounds = true
            glass = v
        }
        glass!.autoresizingMask = [.width, .height]
        addSubview(glass!)

        // Colour wash for the "on" state (also used under real glass as a tint).
        tint.frame = bounds
        tint.cornerRadius = radius
        layer?.addSublayer(tint)

        let d = Self.size.height - 4
        knob.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        knob.cornerRadius = d / 2
        knob.backgroundColor = NSColor(white: 1, alpha: 0.96).cgColor
        knob.borderColor = NSColor(white: 1, alpha: 0.6).cgColor
        knob.borderWidth = 0.5
        knob.shadowColor = NSColor.black.cgColor
        knob.shadowOpacity = 0.28
        knob.shadowRadius = 2.5
        knob.shadowOffset = CGSize(width: 0, height: -1)
        layer?.addSublayer(knob)
        apply(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func knobX() -> CGFloat { isOn ? Self.size.width - Self.size.height / 2 : Self.size.height / 2 }

    private func apply(animated: Bool) {
        let target = CGPoint(x: knobX(), y: Self.size.height / 2)
        let color = isOn ? NSColor.systemGreen.withAlphaComponent(0.75).cgColor : NSColor.clear.cgColor
        if #available(macOS 26.0, *), let g = glass as? NSGlassEffectView {
            g.tintColor = isOn ? NSColor.systemGreen.withAlphaComponent(0.55) : nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = knob.position
        knob.position = target
        tint.backgroundColor = color
        CATransaction.commit()
        if animated {
            // Render-server animations keep running while the menu is tracking.
            let a = CASpringAnimation(keyPath: "position.x")
            a.fromValue = from.x
            a.toValue = target.x
            a.mass = 0.6; a.stiffness = 260; a.damping = 18
            a.duration = a.settlingDuration
            knob.add(a, forKey: "slide")
            let c = CABasicAnimation(keyPath: "backgroundColor")
            c.fromValue = tint.presentation()?.backgroundColor ?? tint.backgroundColor
            c.toValue = color
            c.duration = 0.2
            tint.add(c, forKey: "color")
        }
    }

    func setOn(_ on: Bool) { isOn = on; apply(animated: true) }
}

/// "Enabled" row: label on the left, glass pill on the right. Clicking anywhere on the row toggles it.
final class EnabledRowView: NSView {
    private let pill: GlassPill
    private let onChange: (Bool) -> Void

    init(width: CGFloat, isOn: Bool, onChange: @escaping (Bool) -> Void) {
        pill = GlassPill(isOn: isOn)
        self.onChange = onChange
        let height: CGFloat = 40
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        autoresizingMask = [.width]
        let label = NSTextField(labelWithString: "Enabled")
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
