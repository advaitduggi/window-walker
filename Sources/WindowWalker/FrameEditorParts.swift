import AppKit

/// A start or stop bracket on the frame editor's timeline: a pixel "[" or "]" that sits on a tile's edge. Drag it to snap to another tile edge.
/// `FilmStripView` owns the two of them and turns their drags into `onTrim`.
final class TrimBracket: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    static let width: CGFloat = 12
    let isStart: Bool
    var onBegin: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?   // the pointer's x in the strip's document
    var onEnd: (() -> Void)?
    private var active = false { didSet { needsDisplay = true } }

    init(isStart: Bool) {
        self.isStart = isStart
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.button)
        setAccessibilityLabel(isStart ? "Start bracket" : "Stop bracket")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        let h = bounds.height, w = Self.width, bar: CGFloat = 5
        let barX: CGFloat = isStart ? 0 : w - bar
        let parts = [NSRect(x: barX, y: 0, width: bar, height: h), NSRect(x: 0, y: 0, width: w, height: bar), NSRect(x: 0, y: h - bar, width: w, height: bar)]
        ink.setFill(); for r in parts { r.insetBy(dx: -1, dy: -1).fill() }
        (active ? NSColor.white : cream).setFill(); for r in parts { r.fill() }
        ToggleControl.ballRed.setFill(); NSRect(x: barX + 1.5, y: 8, width: 2, height: max(h - 16, 4)).fill()
    }
    override func mouseDown(with event: NSEvent) { active = true; onBegin?(); report(event) }
    override func mouseDragged(with event: NSEvent) { report(event) }
    override func mouseUp(with event: NSEvent) { active = false; onEnd?() }
    private func report(_ e: NSEvent) { if let s = superview { onDrag?(s.convert(e.locationInWindow, from: nil).x) } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
}

/// The small chip beside the picture readout: the selected picture's size and whether it was moved ("120%", "120% moved"). A click resets the picture.
final class ScaleChip: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    var text = "" { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    var onTap: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private static let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy)
    var idealWidth: CGFloat { ceil(NSAttributedString(string: text, attributes: [.font: Self.font]).size().width) + 14 }

    init() {
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("Reset picture")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        ink.setFill(); PixelShape.block(bounds, notch: 2).fill()
        (hover ? ToggleControl.ballRed : NSColor(srgbRed: 0.30, green: 0.21, blue: 0.25, alpha: 1)).setFill(); PixelShape.block(bounds.insetBy(dx: 1.5, dy: 1.5), notch: 1).fill()
        let t = NSAttributedString(string: text, attributes: [.font: Self.font, .foregroundColor: cream])
        t.draw(at: NSPoint(x: bounds.midX - t.size().width / 2, y: bounds.midY - t.size().height / 2))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
}

/// The floating pill above the selected tile: a dark rounded plate the Copy, Delete and Reset picture buttons sit on.
final class PicturePill: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        ink.setFill(); PixelShape.block(bounds, notch: 3).fill()
        NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.9).setFill(); PixelShape.block(bounds.insetBy(dx: 2, dy: 2), notch: 2).fill()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
