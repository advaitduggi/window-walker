import AppKit

/// A slim card under the header: an icon, one sentence, one action link and a small close button. Used for the strain cause ("Quit Chrome") and
/// for issues (a failed build, a drive pulled out ...). Same data and actions as the old home screen rows, moved up where they are seen.
final class BannerView: PanelCard {
    static let height: CGFloat = 46
    private let symbol: String, tint: NSColor, text: String, actionTitle: String?
    private let onAction: (() -> Void)?, onClose: () -> Void
    private var hoverClose = false { didSet { needsDisplay = true } }
    private var hoverAction = false { didSet { needsDisplay = true } }
    private var actionRect: NSRect = .zero
    private var closeRect: NSRect { NSRect(x: bounds.width - 30, y: (bounds.height - 20) / 2, width: 20, height: 20) }

    init(width: CGFloat, symbol: String, tint: NSColor, text: String, actionTitle: String?, onAction: (() -> Void)?, onClose: @escaping () -> Void) {
        self.symbol = symbol; self.tint = tint; self.text = text; self.actionTitle = actionTitle; self.onAction = onAction; self.onClose = onClose
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        fill = tint.withAlphaComponent(0.08); stroke = tint.withAlphaComponent(0.28)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.group)
        setAccessibilityLabel(text + (actionTitle.map { ", \($0) available" } ?? ""))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [tint]))) {
            img.draw(in: NSRect(x: 12, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        var right = bounds.width - 38
        if let actionTitle {
            let a = NSAttributedString(string: actionTitle, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: hoverAction ? tint.blended(withFraction: 0.2, of: .black) ?? tint : tint])
            let w = ceil(a.size().width)
            actionRect = NSRect(x: right - w - 8, y: (bounds.height - 24) / 2, width: w + 16, height: 24)
            a.draw(at: NSPoint(x: actionRect.minX + 8, y: (bounds.height - a.size().height) / 2))
            right = actionRect.minX - 4
        } else { actionRect = .zero }
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.ink, .paragraphStyle: para])
            .draw(with: NSRect(x: 38, y: 6, width: max(right - 38, 20), height: bounds.height - 12), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        let c = closeRect
        (hoverClose ? Theme.ink.withAlphaComponent(0.12) : NSColor.clear).setFill(); NSBezierPath(ovalIn: c).fill()
        if let x = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 8, weight: .bold).applying(.init(paletteColors: [Theme.inkSoft]))) {
            x.draw(in: NSRect(x: c.midX - x.size.width / 2, y: c.midY - x.size.height / 2, width: x.size.width, height: x.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hoverClose = closeRect.contains(p); hoverAction = actionRect.contains(p)
    }
    override func mouseExited(with event: NSEvent) { hoverClose = false; hoverAction = false }
    override func resetCursorRects() { addCursorRect(closeRect, cursor: .pointingHand); if actionRect != .zero { addCursorRect(actionRect, cursor: .pointingHand) } }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if closeRect.contains(p) { onClose() } else if actionRect != .zero, actionRect.contains(p) { onAction?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { if let a = onAction { a(); return true }; return false }
}

/// A slim row of three text buttons under the panel: Settings…, Hide buddy / Send out, Quit. No card behind it.
final class FooterView: NSView {
    static let height: CGFloat = 30
    override var isFlipped: Bool { true }
    private let settings: FooterButton, toggle: FooterButton, quit: FooterButton

    init(width: CGFloat, onSettings: @escaping () -> Void, onToggle: @escaping () -> Void, onQuit: @escaping () -> Void) {
        settings = FooterButton(symbol: "gearshape", title: "Settings…", key: "⌘,", onTap: onSettings)
        toggle = FooterButton(symbol: "eye.slash", title: "Hide buddy", key: nil, onTap: onToggle)
        quit = FooterButton(symbol: "power", title: "Quit", key: "⌘Q", onTap: onQuit)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        for b in [settings, toggle, quit] { addSubview(b) }
        setAccessibilityElement(false)
        layoutButtons()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// "Hide buddy" while it walks, "Send out" while it rests.
    func setEnabled(_ on: Bool) {
        toggle.set(symbol: on ? "eye.slash" : "power", title: on ? "Hide buddy" : "Send out")
        layoutButtons()
    }
    private func layoutButtons() {
        settings.frame.origin = NSPoint(x: 4, y: 2)
        toggle.frame.origin = NSPoint(x: (bounds.width - toggle.frame.width) / 2, y: 2)
        quit.frame.origin = NSPoint(x: bounds.width - quit.frame.width - 4, y: 2)
    }
    override func layout() { super.layout(); layoutButtons() }
}

final class FooterButton: NSView {
    private var symbol: String, title: String
    private let key: String?, onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(symbol: String, title: String, key: String?, onTap: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.key = key; self.onTap = onTap
        super.init(frame: .zero)
        resize()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
        toolTip = key.map { "\(title) (\($0))" } ?? title
    }
    required init?(coder: NSCoder) { fatalError() }
    private func resize() {
        let w = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
        frame.size = NSSize(width: ceil(w) + 40, height: 26)
    }
    func set(symbol: String, title: String) { self.symbol = symbol; self.title = title; setAccessibilityLabel(title); toolTip = title; resize(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        var iconW: CGFloat = 0
        if hover || pressed { Theme.ink.withAlphaComponent(pressed ? 0.14 : 0.08).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [Theme.inkSoft]))) {
            img.draw(in: NSRect(x: 10, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            iconW = img.size.width
        }
        NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.ink]).draw(at: NSPoint(x: 10 + iconW + 6, y: (bounds.height - 15) / 2))
        if NSApp.keyWindow?.firstResponder === self { let r = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8); NSColor.keyboardFocusIndicatorColor.setStroke(); r.lineWidth = 2; r.stroke() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) { let inside = bounds.contains(convert(event.locationInWindow, from: nil)); pressed = false; if inside { onTap() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func keyDown(with event: NSEvent) { if [36, 49, 76].contains(event.keyCode) { onTap() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
}
