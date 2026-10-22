import AppKit

/// One sprite row in the status menu: checkmark, small static preview of the GIF, and its name.
final class SpriteRowView: NSView {
    private static let tile = NSSize(width: 40, height: 24)
    private static let labelX: CGFloat = 22 + tile.width + 8

    /// Width a row needs for `name`; the menu uses the widest so every row (and its highlight) matches.
    static func preferredWidth(for name: String) -> CGFloat {
        let label = NSTextField(labelWithString: name)
        label.font = .menuFont(ofSize: 13)
        label.sizeToFit()
        return min(max(labelX + label.frame.width + 14, 130), 260)
    }

    private let onPick: () -> Void
    private let label: NSTextField
    private let check: NSTextField
    private var highlighted = false {
        didSet {
            needsDisplay = true
            label.textColor = highlighted ? .selectedMenuItemTextColor : .labelColor
            check.textColor = label.textColor
        }
    }

    init(name: String, width: CGFloat, preview: CGImage?, checked: Bool, onPick: @escaping () -> Void) {
        self.onPick = onPick
        label = NSTextField(labelWithString: name)
        check = NSTextField(labelWithString: checked ? "✓" : "")
        label.font = .menuFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingMiddle
        let labelX = Self.labelX
        let height: CGFloat = 32
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        autoresizingMask = [.width]   // fill the menu if it is wider than the rows
        wantsLayer = true

        check.font = .menuFont(ofSize: 13)
        check.frame = NSRect(x: 7, y: (height - 17) / 2, width: 14, height: 17)
        addSubview(check)

        // Preview on a soft tile so light sprites stay visible on a light menu.
        let tile = CALayer()
        tile.frame = CGRect(x: 22, y: (height - Self.tile.height) / 2, width: Self.tile.width, height: Self.tile.height)
        tile.backgroundColor = NSColor(white: 0.5, alpha: 0.25).cgColor
        tile.cornerRadius = 5
        layer?.addSublayer(tile)
        if let preview {
            let img = CALayer()
            img.contentsGravity = .resizeAspect
            img.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            img.frame = tile.bounds.insetBy(dx: 2, dy: 2)
            img.contents = preview
            tile.addSublayer(img)
        }

        label.frame = NSRect(x: labelX, y: (height - 17) / 2, width: width - labelX - 10, height: 17)
        label.autoresizingMask = [.width]
        addSubview(label)

        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard highlighted else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    override func mouseEntered(with event: NSEvent) { highlighted = true }
    override func mouseExited(with event: NSEvent) { highlighted = false }
    override func mouseUp(with event: NSEvent) {
        onPick()
        enclosingMenuItem?.menu?.cancelTracking()
    }
}
