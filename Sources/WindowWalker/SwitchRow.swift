import AppKit

/// A menu row with a macOS-style toggle switch (capsule track, white knob) in Pokéball red. Drawn with two layers rather
/// than `NSSwitch`, which draws grey inside menus (menu windows are never active). Like the slider rows it is a custom
/// view, so clicking it flips the switch and leaves the menu open.
final class SwitchRowView: NSView {
    private static let track = NSSize(width: 38, height: 22)
    private static let knob: CGFloat = 18
    static let ballRed = NSColor(red: 0.93, green: 0.08, blue: 0.08, alpha: 1)   // Pokéball red

    private let host = NSView()
    private let trackLayer = CALayer()
    private let knobLayer = CALayer()
    private(set) var isOn: Bool
    var onChange: ((Bool) -> Void)?

    init(title: String, on: Bool, width: CGFloat) {
        isOn = on
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 28))
        autoresizingMask = [.width]

        let inset: CGFloat = 14
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: inset, y: 5, width: width - 2 * inset - SwitchRowView.track.width - 8, height: 17)
        addSubview(label)

        host.wantsLayer = true
        host.frame = NSRect(x: width - inset - SwitchRowView.track.width, y: 3, width: SwitchRowView.track.width, height: SwitchRowView.track.height)
        host.autoresizingMask = [.minXMargin]
        trackLayer.frame = host.bounds
        trackLayer.cornerRadius = SwitchRowView.track.height / 2
        let k = SwitchRowView.knob
        knobLayer.bounds = CGRect(x: 0, y: 0, width: k, height: k)
        knobLayer.cornerRadius = k / 2
        knobLayer.backgroundColor = NSColor.white.cgColor
        knobLayer.shadowColor = NSColor.black.cgColor
        knobLayer.shadowOpacity = 0.28
        knobLayer.shadowRadius = 1.2
        knobLayer.shadowOffset = CGSize(width: 0, height: -0.5)
        host.layer?.addSublayer(trackLayer)
        host.layer?.addSublayer(knobLayer)
        addSubview(host)
        place(animated: false)

        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func knobCenterX() -> CGFloat {
        let pad = (SwitchRowView.track.height - SwitchRowView.knob) / 2
        return isOn ? SwitchRowView.track.width - pad - SwitchRowView.knob / 2 : pad + SwitchRowView.knob / 2
    }

    private func trackColor() -> CGColor {
        if isOn { return SwitchRowView.ballRed.cgColor }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return (dark ? NSColor(white: 1, alpha: 0.28) : NSColor(white: 0, alpha: 0.18)).cgColor
    }

    private func place(animated: Bool) {
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        knobLayer.position = CGPoint(x: knobCenterX(), y: SwitchRowView.track.height / 2)
        trackLayer.backgroundColor = trackColor()
        CATransaction.commit()
    }

    /// Sets the switch without calling `onChange` (e.g. to show what really happened after an action).
    func setOn(_ on: Bool, animated: Bool = true) {
        guard on != isOn else { return }
        isOn = on
        place(animated: animated)
    }

    override func viewDidChangeEffectiveAppearance() { place(animated: false) }
    override func viewDidMoveToWindow() { place(animated: false) }   // pick up the menu's real appearance
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        isOn.toggle()
        place(animated: true)
        onChange?(isOn)
    }

    override func accessibilityPerformPress() -> Bool {
        isOn.toggle()
        place(animated: false)
        onChange?(isOn)
        return true
    }

    override func accessibilityValue() -> Any? { isOn ? 1 : 0 }
}
