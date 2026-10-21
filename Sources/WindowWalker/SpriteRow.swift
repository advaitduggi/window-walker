import AppKit

/// One row of the Sprite submenu: checkmark, animated preview of the GIF, and its name.
/// The preview animation runs in the render server and only exists while the submenu is open.
final class SpriteRowView: NSView {
    static let size = NSSize(width: 250, height: 40)
    static let previewHeight: CGFloat = 28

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

    init(name: String, sprite: Sprite?, checked: Bool, onPick: @escaping () -> Void) {
        self.onPick = onPick
        label = NSTextField(labelWithString: name)
        check = NSTextField(labelWithString: checked ? "✓" : "")
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true

        check.font = .menuFont(ofSize: 13)
        check.frame = NSRect(x: 8, y: 11, width: 14, height: 17)
        addSubview(check)

        // Preview on a soft tile so light sprites stay visible on a light menu.
        let tile = CALayer()
        tile.frame = CGRect(x: 26, y: 4, width: 56, height: 32)
        tile.backgroundColor = NSColor(white: 0.5, alpha: 0.25).cgColor
        tile.cornerRadius = 6
        layer?.addSublayer(tile)
        if let sprite {
            let img = CALayer()
            img.contentsGravity = .resizeAspect
            img.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            img.frame = tile.bounds.insetDouble(3)
            img.contents = sprite.frames[0]
            if let a = frameAnimation(for: sprite) { img.add(a, forKey: "frames") }
            tile.addSublayer(img)
        }

        label.font = .menuFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingMiddle
        label.frame = NSRect(x: 92, y: 11, width: Self.size.width - 100, height: 17)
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

private extension CGRect {
    func insetDouble(_ d: CGFloat) -> CGRect { insetBy(dx: d, dy: d) }
}
