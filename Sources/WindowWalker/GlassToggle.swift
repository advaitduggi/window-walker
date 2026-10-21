import AppKit

/// Menu row: title on the left, system switch on the right. Clicking anywhere on the row toggles it.
/// `NSSwitch` adopts the Liquid Glass look automatically on macOS 26+.
final class ToggleRowView: NSView {
    private let toggle = NSSwitch()
    private let onChange: (Bool) -> Void

    init(title: String, width: CGFloat, isOn: Bool, onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        let height: CGFloat = 32
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        autoresizingMask = [.width]

        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 13)
        label.frame = NSRect(x: 14, y: (height - 17) / 2, width: width - 70, height: 17)
        addSubview(label)

        toggle.controlSize = .small
        toggle.state = isOn ? .on : .off
        toggle.target = self
        toggle.action = #selector(switched)
        toggle.sizeToFit()
        toggle.frame.origin = NSPoint(x: width - 14 - toggle.frame.width, y: (height - toggle.frame.height) / 2)
        toggle.autoresizingMask = [.minXMargin]
        addSubview(toggle)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func switched() { onChange(toggle.state == .on) }

    override func mouseUp(with event: NSEvent) {
        toggle.state = toggle.state == .on ? .off : .on
        switched()
    }
}
