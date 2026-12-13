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

/// One continuous capsule under the panel, like the controls row above it: four equal segments (Settings, Awake, Hide / Show, Quit), each an icon over a
/// short label, separated by hairlines. Full names live in tooltips and accessibility labels. If any label would not fit its segment the labels are
/// dropped and the capsule is shorter and icon only: text is never cut.
final class FooterView: NSView {
    static let height: CGFloat = 40   // the gap above it is added by the panel's layout
    static let compactHeight: CGFloat = 32
    override var isFlipped: Bool { true }
    private let settings: FooterButton, awake: FooterButton, toggle: FooterButton, quit: FooterButton
    private var segments: [FooterButton] { [settings, awake, toggle, quit] }
    private(set) var compact = false

    init(width: CGFloat, onSettings: @escaping () -> Void, onAwake: @escaping () -> Void, onToggle: @escaping () -> Void, onQuit: @escaping () -> Void) {
        settings = FooterButton(symbol: "gearshape", label: "Settings", name: "Settings…", key: "⌘,", onTap: onSettings)
        awake = FooterButton(symbol: "bolt", label: "Awake", name: "Stay awake", key: nil, tip: "Stay awake: keep the Mac awake, even with the lid closed", onTap: onAwake)
        toggle = FooterButton(symbol: "eye.slash", label: "Hide", name: "Hide buddy", key: nil, onTap: onToggle)
        quit = FooterButton(symbol: "power", label: "Quit", name: "Quit", key: "⌘Q", danger: true, onTap: onQuit)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        for b in segments { addSubview(b) }
        setAccessibilityElement(false)
        layoutSegments()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The capsule's rectangle (the view is 40 pt; icon only the capsule is 32 pt and centred).
    var capsuleRect: NSRect {
        let h = compact ? Self.compactHeight : Self.height
        return NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
    }

    /// "Hide" while it walks, "Show" while it rests.
    func setEnabled(_ on: Bool) {
        toggle.set(symbol: on ? "eye.slash" : "power", label: on ? "Hide" : "Show", name: on ? "Hide buddy" : "Send out")
        layoutSegments()
    }

    /// Stay awake lit yellow while the Mac is kept awake; dimmed and not clickable when the Mac cannot do it.
    func setStayAwake(_ on: Bool, enabled: Bool = true) {
        awake.setLit(on); awake.isAvailable = enabled
        awake.set(symbol: on ? "bolt.fill" : "bolt", label: on ? "On" : "Awake", name: "Stay awake")
        awake.toolTip = !enabled ? "Stay awake isn't available on this Mac" : on ? "Stay awake (on): the Mac will not sleep, even with the lid closed. Click to turn off." : "Stay awake: keep the Mac awake, even with the lid closed"
        layoutSegments()
    }

    private func layoutSegments() {
        let segW = bounds.width / 4
        compact = segments.contains { $0.labelWidth > segW - 8 }   // never cut a label: drop them all
        let cap = capsuleRect
        for (i, b) in segments.enumerated() {
            b.showsLabel = !compact
            b.frame = NSRect(x: CGFloat(i) * segW, y: cap.minY, width: segW, height: cap.height)
        }
        needsDisplay = true
    }
    override func layout() { super.layout(); layoutSegments() }

    override func draw(_ dirtyRect: NSRect) {
        let r = capsuleRect.insetBy(dx: 0.5, dy: 0.5)
        let cap = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        Theme.buttonFill.setFill(); cap.fill()
        Theme.headerStroke.setStroke(); cap.lineWidth = 1; cap.stroke()
        let h = capsuleRect.height * 0.55, segW = bounds.width / 4
        for i in 1..<4 { Theme.cardStroke.setFill(); NSRect(x: CGFloat(i) * segW - 0.5, y: capsuleRect.midY - h / 2, width: 1, height: h).fill() }
    }
}

/// One segment of the footer capsule: an icon over a short label. Hover washes only this segment (clipped to the capsule's rounded ends), press is darker,
/// keyboard focus draws a ring inside the segment.
final class FooterButton: NSView {
    private var symbol: String, label: String, name: String
    private let key: String?, danger: Bool, onTap: () -> Void
    private let text = NSTextField(labelWithString: "")
    private var hover = false { didSet { needsDisplay = true; refreshText() } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var lit = false
    var isAvailable = true { didSet { alphaValue = isAvailable ? 1 : 0.4; needsDisplay = true; refreshText(); setAccessibilityEnabled(isAvailable) } }
    var showsLabel = true { didSet { text.isHidden = !showsLabel; needsDisplay = true } }
    override var isFlipped: Bool { true }
    static let yellow = NSColor(srgbRed: 1, green: 0.78, blue: 0, alpha: 1)
    private static let labelFont = NSFont.systemFont(ofSize: 9.5, weight: .medium)

    var labelWidth: CGFloat { ceil((label as NSString).size(withAttributes: [.font: Self.labelFont]).width) }
    func setLit(_ v: Bool) { lit = v; setAccessibilityValue(v ? "on" : "off"); needsDisplay = true; refreshText() }

    init(symbol: String, label: String, name: String, key: String?, tip: String? = nil, danger: Bool = false, onTap: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.name = name; self.key = key; self.danger = danger; self.onTap = onTap
        super.init(frame: .zero)
        text.font = Self.labelFont; text.alignment = .center; text.lineBreakMode = .byClipping; text.maximumNumberOfLines = 1
        text.isBordered = false; text.drawsBackground = false; text.isSelectable = false
        text.setAccessibilityElement(false)
        addSubview(text)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(name)
        toolTip = tip ?? key.map { "\(name) (\($0))" } ?? name
        refreshText()
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(symbol: String, label: String, name: String) {
        self.symbol = symbol; self.label = label; self.name = name
        setAccessibilityLabel(name)
        if !name.hasPrefix("Stay") { toolTip = key.map { "\(name) (\($0))" } ?? name }
        needsDisplay = true; refreshText()
    }

    private var tint: NSColor {
        if danger && hover && isAvailable { return ToggleControl.ballRed }
        if lit { return Self.yellow.blended(withFraction: 0.25, of: .black) ?? Self.yellow }
        return Theme.inkSoft
    }
    private func refreshText() { text.stringValue = label; text.textColor = tint; needsDisplay = true }

    override func layout() {
        super.layout()
        text.frame = NSRect(x: 0, y: bounds.height / 2 + 4, width: bounds.width, height: 13)
    }
    /// The label view must not take clicks or tooltips: the whole segment answers (`point` is in the superview's coordinates).
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(convert(point, from: superview)) ? self : nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let footer = superview as? FooterView else { return }
        NSGraphicsContext.saveGraphicsState()
        let cap = footer.capsuleRect.offsetBy(dx: -frame.minX, dy: -frame.minY).insetBy(dx: 0.5, dy: 0.5)   // the capsule in this segment's coordinates
        NSBezierPath(roundedRect: cap, xRadius: cap.height / 2, yRadius: cap.height / 2).addClip()
        if lit { Self.yellow.withAlphaComponent(0.22).setFill(); bounds.fill() }
        if pressed && isAvailable { Theme.plum.withAlphaComponent(0.20).setFill(); bounds.fill() }
        else if hover && isAvailable { NSColor.white.withAlphaComponent(0.45).setFill(); bounds.fill() }
        NSGraphicsContext.restoreGraphicsState()
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [tint]))) {
            let y = showsLabel ? bounds.height / 2 - 4 - img.size.height / 2 - 1 : (bounds.height - img.size.height) / 2
            img.draw(in: NSRect(x: (bounds.width - img.size.width) / 2, y: y, width: img.size.width, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if window?.firstResponder === self {   // inside the segment and inside the capsule's rounded end
            NSGraphicsContext.saveGraphicsState()
            let cap = footer.capsuleRect.offsetBy(dx: -frame.minX, dy: -frame.minY)
            NSBezierPath(roundedRect: cap, xRadius: cap.height / 2, yRadius: cap.height / 2).addClip()
            let f = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 8, yRadius: 8); NSColor.keyboardFocusIndicatorColor.setStroke(); f.lineWidth = 2; f.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func resetCursorRects() { if isAvailable { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { if isAvailable { pressed = true } }
    override func mouseUp(with event: NSEvent) { let inside = bounds.contains(convert(event.locationInWindow, from: nil)); pressed = false; if inside, isAvailable { onTap() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { isAvailable }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func keyDown(with event: NSEvent) { if [36, 49, 76].contains(event.keyCode), isAvailable { onTap() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { guard isAvailable else { return false }; onTap(); return true }
}
