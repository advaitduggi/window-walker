import AppKit

/// Collapsible section header for the settings groups: title on the left, a disclosure chevron on the right.
/// A click toggles `collapsed` and reports it; the menu keeps tracking (custom views don't close it), so the
/// owner hides/shows the group's items in place.
final class GroupHeaderView: NSView {
    private let chevron = NSImageView()
    private(set) var collapsed: Bool
    var onToggle: ((Bool) -> Void)?

    init(title: String, collapsed: Bool, width: CGFloat) {
        self.collapsed = collapsed
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        autoresizingMask = [.width]
        let inset: CGFloat = 14
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.frame = NSRect(x: inset, y: 3, width: width - 2 * inset - 16, height: 16)
        chevron.contentTintColor = .secondaryLabelColor
        chevron.frame = NSRect(x: width - inset - 12, y: 4, width: 12, height: 16)
        chevron.autoresizingMask = [.minXMargin]
        chevron.setAccessibilityElement(false)
        addSubview(label)
        addSubview(chevron)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        updateChevron()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateChevron() {
        chevron.image = NSImage(systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        collapsed.toggle()
        updateChevron()
        onToggle?(collapsed)
    }
}
