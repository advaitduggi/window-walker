import AppKit

/// One sprite row in a franchise submenu: a pokeball marks the active sprite, then a small static
/// preview of the GIF (loaded on first draw, so only submenus that are actually shown pay for it) and its name. Drawn by hand (no subviews) and highlighted through the
/// menu's own highlight state, so mouse and keyboard navigation both look native.
final class SpriteRowView: NSView {
    private static let tile = NSSize(width: 40, height: 24)
    private static let height: CGFloat = 32
    private static let tileX: CGFloat = 24
    private static let labelX: CGFloat = tileX + tile.width + 8
    private static let font = NSFont.menuFont(ofSize: 0)
    private static let ball = pokeballIcon(side: 13)

    /// Width a row needs for `name`; the menu uses the widest so every row (and its highlight) matches.
    static func preferredWidth(for name: String) -> CGFloat {
        let w = (name as NSString).size(withAttributes: [.font: font]).width
        return min(max(labelX + ceil(w) + 16, 130), 260)
    }

    private let name: String
    private let loadPreview: () -> CGImage?
    private lazy var preview: NSImage? = loadPreview().map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    private let checked: Bool
    private let onPick: () -> Void
    private var hover = false { didSet { needsDisplay = true } }

    init(name: String, width: CGFloat, preview: @escaping () -> CGImage?, checked: Bool, onPick: @escaping () -> Void) {
        self.name = name
        self.loadPreview = preview
        self.checked = checked
        self.onPick = onPick
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]   // fill the menu if it is wider than the rows
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(name)
        setAccessibilityValue(checked ? "selected" : nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityPerformPress() -> Bool { pick(); return true }

    override func draw(_ dirtyRect: NSRect) {
        let hi = hover || (enclosingMenuItem?.isHighlighted ?? false)
        if hi {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        let h = bounds.height

        if checked {
            Self.ball.draw(in: NSRect(x: 8, y: (h - 13) / 2, width: 13, height: 13))
        }

        // Soft tile so light sprites stay visible on a light menu.
        let tile = NSRect(x: Self.tileX, y: (h - Self.tile.height) / 2, width: Self.tile.width, height: Self.tile.height)
        (hi ? NSColor.white.withAlphaComponent(0.22) : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 5, yRadius: 5).fill()
        if let preview, preview.size.width > 0, preview.size.height > 0 {
            let box = tile.insetBy(dx: 2, dy: 2)
            let s = min(box.width / preview.size.width, box.height / preview.size.height)
            let size = NSSize(width: preview.size.width * s, height: preview.size.height * s)
            preview.draw(in: NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height),
                         from: .zero, operation: .sourceOver, fraction: 1)
        }

        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingMiddle
        let text = NSAttributedString(string: name, attributes: [
            .font: Self.font,
            .foregroundColor: hi ? NSColor.selectedMenuItemTextColor : NSColor.labelColor,
            .paragraphStyle: para,
        ])
        let th = text.size().height
        text.draw(in: NSRect(x: Self.labelX, y: (h - th) / 2, width: bounds.width - Self.labelX - 12, height: th))
    }

    // Hover is tracked here; keyboard navigation still comes through the menu item's highlight.
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { pick() }

    private func pick() {
        onPick()
        // Close the whole menu, not just the franchise submenu this row lives in.
        var menu = enclosingMenuItem?.menu
        while let parent = menu?.supermenu { menu = parent }
        menu?.cancelTracking()
    }
}
