import AppKit

/// Rows that can be greyed out while the setting they depend on is off (e.g. the bedtime sliders without "Sleep at night").
protocol Dimmable: AnyObject {
    func setDimmed(_ dimmed: Bool)
}

/// The switch itself, sized like the system `NSSwitch` (54x24): a Pokéball-red track with a white knob under the system's
/// Liquid Glass (`NSGlassEffectView`, macOS 26+, light mode; a plain white pill with a shadow in dark mode and before macOS 26). The real `NSSwitch` is not used
/// because it draws grey inside menus (menu windows are never active), which would lose both the colour and a clear on/off.
/// `defaults write local.windowwalker nativeSwitches -bool true` forces it anyway; `glassSwitches -bool false` gives the plain
/// white knob. Custom views in a menu leave it open, so flipping a switch never closes the menu.
final class ToggleControl: NSView {
    static let size = NSSize(width: 54, height: 24)
    private static let knob = NSSize(width: 34, height: 20)
    static let ballRed = NSColor.systemRed   // Pokéball red, as Apple's system red (adapts to dark mode and contrast settings)

    private let trackLayer = CALayer()
    private var knobView: NSView?
    private var native: NSSwitch?
    private(set) var isOn: Bool
    private let accent: NSColor
    var onChange: ((Bool) -> Void)?
    var isEnabledLook = true { didSet { alphaValue = isEnabledLook ? 1 : 0.4 } }

    init(on: Bool, accent: NSColor = ToggleControl.ballRed) {
        isOn = on
        self.accent = accent
        super.init(frame: NSRect(origin: .zero, size: ToggleControl.size))
        wantsLayer = true
        if UserDefaults.standard.bool(forKey: "nativeSwitches") {
            let s = NSSwitch()
            s.state = on ? .on : .off
            s.frame = bounds
            s.target = self
            s.action = #selector(nativeToggled)
            addSubview(s)
            native = s
        } else {
            trackLayer.frame = bounds
            trackLayer.cornerRadius = ToggleControl.size.height / 2
            layer?.addSublayer(trackLayer)
            // A white pill (so the knob stays white in dark mode too) with the system's Liquid Glass over it.
            let k = NSView()
            k.wantsLayer = true
            k.layer?.backgroundColor = NSColor(white: 1, alpha: 0.94).cgColor
            k.layer?.cornerRadius = ToggleControl.knob.height / 2
            k.layer?.cornerCurve = .continuous
            // System glass renders dark in dark mode, so there the knob stays a plain white pill (menus are rebuilt on every
            // open, so the system appearance is always current here).
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if #available(macOS 26, *), !dark, UserDefaults.standard.object(forKey: "glassSwitches") as? Bool ?? true {
                let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: ToggleControl.knob))
                glass.cornerRadius = ToggleControl.knob.height / 2
                glass.autoresizingMask = [.width, .height]
                glass.appearance = NSAppearance(named: .aqua)
                k.addSubview(glass)
            } else {
                k.layer?.shadowColor = NSColor.black.cgColor
                k.layer?.shadowOpacity = 0.28
                k.layer?.shadowRadius = 1.2
                k.layer?.shadowOffset = CGSize(width: 0, height: -0.5)
            }
            k.frame = knobFrame()
            addSubview(k)
            knobView = k
            place(animated: false)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { ToggleControl.size }

    private func knobFrame() -> NSRect {
        let pad = (ToggleControl.size.height - ToggleControl.knob.height) / 2
        let x = isOn ? ToggleControl.size.width - pad - ToggleControl.knob.width : pad
        return NSRect(x: x, y: pad, width: ToggleControl.knob.width, height: ToggleControl.knob.height)
    }

    private func trackColor() -> CGColor {
        if isOn { return accent.cgColor }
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

    /// Sets the switch without calling `onChange` (to show what really happened after an action).
    func setOn(_ on: Bool, animated: Bool = true) {
        guard on != isOn else { return }
        isOn = on
        native?.state = on ? .on : .off
        place(animated: animated)
    }

    /// A click or accessibility press: flips and reports.
    func flip(animated: Bool = true) {
        guard isEnabledLook else { return }
        isOn.toggle()
        native?.state = isOn ? .on : .off
        place(animated: animated)
        onChange?(isOn)
    }

    @objc private func nativeToggled() {
        isOn = native?.state == .on
        onChange?(isOn)
    }

    override func viewDidChangeEffectiveAppearance() { place(animated: false) }
    override func viewDidMoveToWindow() { place(animated: false) }   // pick up the menu's real appearance
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { flip() }
}
