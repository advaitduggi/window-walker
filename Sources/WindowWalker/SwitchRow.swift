import AppKit

/// A menu row for an on/off setting: a plain-language title, an optional one-line explanation under it, and the switch on
/// the right. Clicking anywhere on the row flips it and leaves the menu open. Greys out (`setDimmed`) while the setting it
/// depends on is off.
final class SwitchRowView: NSView, Dimmable {
    static let ballRed = ToggleControl.ballRed
    private let toggle: ToggleControl
    private let labels: [NSTextField]
    private var subtitleLabel: NSTextField?
    var subtitleText: String? { subtitleLabel?.stringValue }
    var onChange: ((Bool) -> Void)? { didSet { toggle.onChange = onChange } }
    var isOn: Bool { toggle.isOn }

    init(title: String, subtitle: String? = nil, on: Bool, width: CGFloat, accent: NSColor = ToggleControl.ballRed) {
        toggle = ToggleControl(on: on, accent: accent)
        let height: CGFloat = subtitle == nil ? 30 : 42
        let inset: CGFloat = 16
        let textWidth = width - 2 * inset - ToggleControl.size.width - 12
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = Theme.ink
        var all = [titleLabel]
        if let subtitle {
            let sub = NSTextField(wrappingLabelWithString: subtitle)
            sub.font = .systemFont(ofSize: 10.5)
            sub.textColor = Theme.inkSoft
            sub.maximumNumberOfLines = 1
            sub.lineBreakMode = .byTruncatingTail
            sub.frame = NSRect(x: inset, y: 5, width: textWidth, height: 14)
            titleLabel.frame = NSRect(x: inset, y: 20, width: textWidth, height: 17)
            all.append(sub)
        } else {
            titleLabel.frame = NSRect(x: inset, y: (height - 17) / 2, width: textWidth, height: 17)
        }
        labels = all
        subtitleLabel = all.count > 1 ? all[1] : nil
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        autoresizingMask = [.width]
        all.forEach(addSubview)
        toggle.frame.origin = NSPoint(x: width - inset - ToggleControl.size.width, y: (height - ToggleControl.size.height) / 2)
        toggle.autoresizingMask = [.minXMargin]
        addSubview(toggle)
        toolTip = subtitle
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Sets the switch without calling `onChange` (e.g. to show what really happened after an action).
    func setOn(_ on: Bool, animated: Bool = true) { toggle.setOn(on, animated: animated) }

    func setSubtitle(_ text: String) { subtitleLabel?.stringValue = text; toolTip = text }

    func setDimmed(_ dimmed: Bool) {
        toggle.isEnabledLook = !dimmed
        labels.forEach { $0.alphaValue = dimmed ? 0.4 : 1 }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { toggle.flip() }
    override func accessibilityPerformPress() -> Bool { toggle.flip(animated: false); return true }
    override func accessibilityValue() -> Any? { toggle.isOn ? 1 : 0 }
}
