import AppKit

/// Collapsible section header, styled like a Settings row: a rounded tile in the section's colour with a white icon, the
/// section title, a short plain-language hint, and a quiet disclosure chevron.
/// A click toggles `collapsed` and reports it; the menu keeps tracking (custom views don't close it), so the owner
/// hides/shows the section's items in place.
final class GroupHeaderView: NSView {
    private let chevron = NSImageView()
    private(set) var collapsed: Bool
    var onToggle: ((Bool) -> Void)?

    init(title: String, symbol: String, hint: String, accent: NSColor, collapsed: Bool, width: CGFloat) {
        self.collapsed = collapsed
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 46))
        autoresizingMask = [.width]
        let inset: CGFloat = 16
        let tile = NSView(frame: NSRect(x: inset, y: 10, width: 26, height: 26))
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 7
        tile.layer?.cornerCurve = .continuous
        tile.layer?.backgroundColor = accent.cgColor
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold)) ?? NSImage())
        icon.contentTintColor = .white
        icon.frame = tile.bounds
        tile.addSubview(icon)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.frame = NSRect(x: inset + 36, y: 23, width: width - 2 * inset - 60, height: 16)
        let sub = NSTextField(labelWithString: hint)
        sub.font = .systemFont(ofSize: 11)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail
        sub.frame = NSRect(x: inset + 36, y: 7, width: width - 2 * inset - 60, height: 14)
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.frame = NSRect(x: width - inset - 12, y: 15, width: 12, height: 16)
        chevron.autoresizingMask = [.minXMargin]
        chevron.setAccessibilityElement(false)
        [tile, label, sub, chevron].forEach(addSubview)
        toolTip = hint
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        updateChevron()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateChevron() {
        chevron.image = NSImage(systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        collapsed.toggle()
        updateChevron()
        onToggle?(collapsed)
    }

    override func accessibilityPerformPress() -> Bool { mouseUp(with: NSEvent()); return true }
}
