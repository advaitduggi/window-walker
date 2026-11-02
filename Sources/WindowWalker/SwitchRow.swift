import AppKit

/// A menu row with a macOS-style toggle switch, sized like the system `NSSwitch` (54x24).
///
/// The default look is a Pokéball-red track with a white knob under the system's Liquid Glass (`NSGlassEffectView`,
/// macOS 26+; a plain white pill with a shadow before that). The real `NSSwitch` isn't used by default because it draws grey inside menus (menu
/// windows are never active), which would lose both the colour and a clear on/off; set the `nativeSwitches` default
/// (`defaults write local.windowwalker nativeSwitches -bool true`) to use it anyway, or `glassSwitches -bool false` for a
/// plain white knob without the glass. Like the slider rows this is a
/// custom view, so clicking it flips the switch in place and leaves the menu open.
final class SwitchRowView: NSView {
    private static let track = NSSize(width: 54, height: 24)
    private static let knob = NSSize(width: 34, height: 20)
    static let ballRed = NSColor(red: 0.93, green: 0.08, blue: 0.08, alpha: 1)   // Pokéball red

    private let host = NSView()
    private let trackLayer = CALayer()
    private var knobView: NSView?
    private var native: NSSwitch?
    private(set) var isOn: Bool
    var onChange: ((Bool) -> Void)?

    init(title: String, on: Bool, width: CGFloat) {
        isOn = on
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        autoresizingMask = [.width]

        let inset: CGFloat = 14
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: inset, y: 6, width: width - 2 * inset - SwitchRowView.track.width - 8, height: 17)
        addSubview(label)

        host.wantsLayer = true
        host.frame = NSRect(x: width - inset - SwitchRowView.track.width, y: 3, width: SwitchRowView.track.width, height: SwitchRowView.track.height)
        host.autoresizingMask = [.minXMargin]
        addSubview(host)

        if UserDefaults.standard.bool(forKey: "nativeSwitches") {
            let s = NSSwitch()
            s.state = on ? .on : .off
            s.frame = host.bounds
            s.target = self
            s.action = #selector(nativeToggled)
            host.addSubview(s)
            native = s
        } else {
            trackLayer.frame = host.bounds
            trackLayer.cornerRadius = SwitchRowView.track.height / 2
            host.layer?.addSublayer(trackLayer)
            // A white pill (so the knob stays white in dark mode too) with the system's Liquid Glass over it.
            let k = NSView()
            k.wantsLayer = true
            k.layer?.backgroundColor = NSColor(white: 1, alpha: 0.94).cgColor
            k.layer?.cornerRadius = SwitchRowView.knob.height / 2
            if #available(macOS 26, *), UserDefaults.standard.object(forKey: "glassSwitches") as? Bool ?? true {
                let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: SwitchRowView.knob))
                glass.cornerRadius = SwitchRowView.knob.height / 2
                glass.autoresizingMask = [.width, .height]
                glass.appearance = NSAppearance(named: .aqua)   // light glass in dark mode too, like the system switch's white knob
                k.addSubview(glass)
            } else {
                k.layer?.shadowColor = NSColor.black.cgColor
                k.layer?.shadowOpacity = 0.28
                k.layer?.shadowRadius = 1.2
                k.layer?.shadowOffset = CGSize(width: 0, height: -0.5)
            }
            k.frame = knobFrame()
            host.addSubview(k)
            knobView = k
            place(animated: false)
        }

        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func knobFrame() -> NSRect {
        let pad = (SwitchRowView.track.height - SwitchRowView.knob.height) / 2
        let x = isOn ? SwitchRowView.track.width - pad - SwitchRowView.knob.width : pad
        return NSRect(x: x, y: pad, width: SwitchRowView.knob.width, height: SwitchRowView.knob.height)
    }

    private func trackColor() -> CGColor {
        if isOn { return SwitchRowView.ballRed.cgColor }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return (dark ? NSColor(white: 1, alpha: 0.28) : NSColor(white: 0, alpha: 0.18)).cgColor
    }

    private func place(animated: Bool) {
        guard let knobView else { return }
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.2)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        trackLayer.backgroundColor = trackColor()
        CATransaction.commit()
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                knobView.animator().frame = knobFrame()
            }
        } else {
            knobView.frame = knobFrame()
        }
    }

    /// Sets the switch without calling `onChange` (e.g. to show what really happened after an action).
    func setOn(_ on: Bool, animated: Bool = true) {
        guard on != isOn else { return }
        isOn = on
        native?.state = on ? .on : .off
        place(animated: animated)
    }

    override func viewDidChangeEffectiveAppearance() { place(animated: false) }
    override func viewDidMoveToWindow() { place(animated: false) }   // pick up the menu's real appearance
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func flip(animated: Bool) {
        isOn.toggle()
        native?.state = isOn ? .on : .off
        place(animated: animated)
        onChange?(isOn)
    }

    @objc private func nativeToggled() {
        isOn = native?.state == .on
        onChange?(isOn)
    }

    override func mouseUp(with event: NSEvent) { flip(animated: true) }
    override func accessibilityPerformPress() -> Bool { flip(animated: false); return true }
    override func accessibilityValue() -> Any? { isOn ? 1 : 0 }
}
