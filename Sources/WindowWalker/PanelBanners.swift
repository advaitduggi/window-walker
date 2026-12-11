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
    static let height: CGFloat = 28   // the gap above it is added by the panel's layout
    override var isFlipped: Bool { true }
    private let settings: FooterButton, awake: FooterButton, toggle: FooterButton, quit: FooterButton

    init(width: CGFloat, onSettings: @escaping () -> Void, onAwake: @escaping () -> Void, onToggle: @escaping () -> Void, onQuit: @escaping () -> Void) {
        settings = FooterButton(symbol: "gearshape", title: "Settings…", key: "⌘,", onTap: onSettings)
        awake = FooterButton(symbol: "bolt", title: "Stay awake", key: nil, tip: "Keep the Mac awake, even with the lid closed", onTap: onAwake)
        toggle = FooterButton(symbol: "eye.slash", title: "Hide buddy", key: nil, onTap: onToggle)
        quit = FooterButton(symbol: "power", title: "Quit", key: "⌘Q", danger: true, onTap: onQuit)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        for b in [settings, awake, toggle, quit] { addSubview(b) }
        setAccessibilityElement(false)
        layoutButtons()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// "Hide buddy" while it walks, "Send out" while it rests.
    func setEnabled(_ on: Bool) { toggle.set(symbol: on ? "eye.slash" : "power", title: on ? "Hide buddy" : "Send out") }

    /// Stay awake: bolt lit yellow while the Mac is kept awake.
    func setStayAwake(_ on: Bool, enabled: Bool = true) { awake.setLit(on); awake.set(symbol: on ? "bolt.fill" : "bolt", title: "Stay awake"); awake.toolTip = !enabled ? "Stay awake isn't available on this Mac" : on ? "Stay awake (on): the Mac will not sleep, even with the lid closed. Click to turn off." : "Stay awake: keep the Mac awake, even with the lid closed" }

    /// Four equal pills sharing the width, 6 pt apart.
    private func layoutButtons() {
        let gap: CGFloat = 6, w = (bounds.width - 3 * gap) / 4
        for (i, b) in [settings, awake, toggle, quit].enumerated() { b.frame = NSRect(x: CGFloat(i) * (w + gap), y: 0, width: w, height: Self.height) }
    }
    override func layout() { super.layout(); layoutButtons() }
}

/// A 28 pt pill like the header's round buttons: button fill and hairline at rest, white wash on hover, darker on press.
final class FooterButton: NSView {
    private var symbol: String, title: String
    private let key: String?, danger: Bool, onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    private var lit = false
    static let yellow = NSColor(srgbRed: 1, green: 0.78, blue: 0, alpha: 1)
    func setLit(_ v: Bool) { lit = v; setAccessibilityValue(v ? "on" : "off"); needsDisplay = true }
    init(symbol: String, title: String, key: String?, tip: String? = nil, danger: Bool = false, onTap: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.key = key; self.danger = danger; self.onTap = onTap
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
        toolTip = tip ?? key.map { "\(title) (\($0))" } ?? title
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(symbol: String, title: String) { self.symbol = symbol; self.title = title; setAccessibilityLabel(title); if !title.hasPrefix("Stay") { toolTip = title }; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let pill = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
        (pressed ? NSColor.white.withAlphaComponent(0.25) : hover ? NSColor.white.withAlphaComponent(0.55) : Theme.buttonFill).setFill(); pill.fill()
        (pressed ? Theme.plum.withAlphaComponent(0.28) : Theme.headerStroke).setStroke(); pill.lineWidth = 1; pill.stroke()
        let red = danger && hover
        let iconColor = red ? ToggleControl.ballRed : lit ? Self.yellow.blended(withFraction: 0.25, of: .black) ?? Self.yellow : Theme.inkSoft
        var iconW: CGFloat = 0
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [iconColor])))
        if let img { iconW = img.size.width + 5 }
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        let s = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: red ? ToggleControl.ballRed : Theme.ink, .paragraphStyle: para])
        let tw = min(ceil(s.size().width), bounds.width - 20 - iconW)
        let x0 = (bounds.width - iconW - tw) / 2
        if let img { img.draw(in: NSRect(x: x0, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        s.draw(with: NSRect(x: x0 + iconW, y: (bounds.height - 15) / 2, width: tw, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if window?.firstResponder === self { let f = NSBezierPath(roundedRect: bounds.insetBy(dx: -1, dy: -1), xRadius: 15, yRadius: 15); NSColor.keyboardFocusIndicatorColor.setStroke(); f.lineWidth = 2; f.stroke() }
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
