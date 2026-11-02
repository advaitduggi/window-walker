import AppKit

/// A labeled slider row for the status menu: title and live value on top, the slider between two
/// end icons below (like the system Sound menu). The value is committed on mouse release (or key
/// press) so the walk animation isn't restarted on every drag step. `onLive`, if given, fires on every step
/// (only for cheap, non-restarting effects such as previewing a position).
final class SliderRowView: NSView {
    private let valueLabel = NSTextField(labelWithString: "")
    private let slider: NSSlider
    private let format: (Double) -> String
    private let onCommit: (Double) -> Void
    private let onLive: ((Double) -> Void)?

    init(title: String, low: String, high: String, range: ClosedRange<Double>, value: Double, width: CGFloat,
         format: @escaping (Double) -> String, onLive: ((Double) -> Void)? = nil, onCommit: @escaping (Double) -> Void) {
        self.format = format
        self.onLive = onLive
        self.onCommit = onCommit
        slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 54))
        autoresizingMask = [.width]

        let inset: CGFloat = 14
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .menuFont(ofSize: 0)
        titleLabel.frame = NSRect(x: inset, y: 32, width: width / 2 - inset, height: 17)

        valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.stringValue = format(value)
        valueLabel.frame = NSRect(x: width / 2, y: 32, width: width / 2 - inset, height: 17)
        valueLabel.autoresizingMask = [.minXMargin]

        slider.target = self
        slider.action = #selector(moved)
        slider.isContinuous = true
        slider.setAccessibilityLabel(title)
        slider.frame = NSRect(x: inset + 20, y: 8, width: width - 2 * (inset + 20), height: 20)
        slider.autoresizingMask = [.width]

        for v in [titleLabel, valueLabel, slider, icon(low, x: inset, mask: []), icon(high, x: width - inset - 16, mask: [.minXMargin])] {
            addSubview(v)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func icon(_ symbol: String, x: CGFloat, mask: NSView.AutoresizingMask) -> NSView {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
        let v = NSImageView(image: image ?? NSImage())
        v.contentTintColor = .secondaryLabelColor
        v.frame = NSRect(x: x, y: 8, width: 16, height: 20)
        v.autoresizingMask = mask
        v.setAccessibilityElement(false)
        return v
    }

    @objc private func moved() {
        let v = slider.doubleValue
        valueLabel.stringValue = format(v)
        onLive?(v)
        let t = NSApp.currentEvent?.type
        if t == .leftMouseUp || t == .keyDown || t == nil { onCommit(v) }
    }
}
