import AppKit

/// A view whose origin is at the top left, so stacked rows and scroll content start at the top.
final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// A small section title above a group of rows ("Work", "Around your Mac").
final class HeaderRowView: NSView {
    init(_ title: String, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        autoresizingMask = [.width]
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.frame = NSRect(x: 16, y: 4, width: width - 32, height: 15)
        addSubview(label)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// A rounded pill: either a filter (the franchise chips) or a quick toggle (Focus, Nap, Roam, Games). Lit in Pokéball red when on.
final class ChipButton: NSView {
    private let title: String
    private let symbol: String?
    var isOn: Bool { didSet { if isOn != oldValue { needsDisplay = true; setAccessibilityValue(isOn ? "on" : "off") } } }
    private let onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    init(title: String, symbol: String? = nil, on: Bool, onTap: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.isOn = on; self.onTap = onTap
        let text = (title as NSString).size(withAttributes: [.font: Self.font]).width
        super.init(frame: NSRect(x: 0, y: 0, width: ceil(text) + 22 + (symbol == nil ? 0 : 17), height: 26))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        setAccessibilityValue(on ? "on" : "off")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        if isOn { ToggleControl.ballRed.withAlphaComponent(pressed ? 0.28 : 0.16).setFill() }
        else { NSColor.labelColor.withAlphaComponent(pressed ? 0.16 : hover ? 0.12 : 0.07).setFill() }
        pill.fill()
        if isOn { ToggleControl.ballRed.withAlphaComponent(0.55).setStroke(); pill.lineWidth = 1; pill.stroke() }
        let ink = isOn ? ToggleControl.ballRed : NSColor.labelColor
        var x: CGFloat = 11
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [ink]))) {
            img.draw(in: NSRect(x: x, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height))
            x += 17
        }
        let text = NSAttributedString(string: title, attributes: [.font: Self.font, .foregroundColor: ink])
        text.draw(at: NSPoint(x: x, y: (bounds.height - text.size().height) / 2))
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) { let inside = bounds.contains(convert(event.locationInWindow, from: nil)); pressed = false; if inside { onTap() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
}

/// One buddy in the picker grid: its preview on a soft tile, the name under it, and a ring (with a tiny pokéball) on the one
/// that is out. The preview loads on first draw, so only tiles that are shown pay for it.
final class SpriteTile: NSView {
    static let size = NSSize(width: 82, height: 94)
    private static let ball = pokeballIcon(side: 14)
    private let name: String
    private let loadPreview: () -> CGImage?
    private lazy var preview: NSImage? = loadPreview().map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    var checked: Bool { didSet { if checked != oldValue { needsDisplay = true; setAccessibilityValue(checked ? "selected" : nil) } } }
    private let onPick: () -> Void
    private var hover = false { didSet { needsDisplay = true } }

    init(name: String, preview: @escaping () -> CGImage?, checked: Bool, onPick: @escaping () -> Void) {
        self.name = name; self.loadPreview = preview; self.checked = checked; self.onPick = onPick
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
        setAccessibilityValue(checked ? "selected" : nil)
        toolTip = name
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: (bounds.width - 66) / 2, y: bounds.height - 70, width: 66, height: 66)
        let tile = NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14)
        NSColor.labelColor.withAlphaComponent(hover ? 0.13 : 0.07).setFill()
        tile.fill()
        if let preview, preview.size.width > 0, preview.size.height > 0 {
            let inner = box.insetBy(dx: 7, dy: 7)
            let s = min(inner.width / preview.size.width, inner.height / preview.size.height)
            let size = NSSize(width: preview.size.width * s, height: preview.size.height * s)
            preview.draw(in: NSRect(x: inner.midX - size.width / 2, y: inner.midY - size.height / 2, width: size.width, height: size.height),
                         from: .zero, operation: .sourceOver, fraction: 1)
        }
        if checked {
            ToggleControl.ballRed.setStroke()
            let ring = NSBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), xRadius: 13, yRadius: 13)
            ring.lineWidth = 2
            ring.stroke()
            Self.ball.draw(in: NSRect(x: box.maxX - 11, y: box.maxY - 11, width: 14, height: 14))
        }
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingMiddle
        NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: checked ? .semibold : .regular),
                                                       .foregroundColor: NSColor.labelColor, .paragraphStyle: para])
            .draw(in: NSRect(x: 2, y: 4, width: bounds.width - 4, height: 14))
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onPick() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onPick(); return true }
}

/// A full-width tappable line with an icon (Add Your Own GIF…, Reset All Settings…, Quit): highlights on hover.
final class ActionRowView: NSView {
    private let title: String
    private let image: NSImage?
    private let tint: NSColor
    private let onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }

    init(title: String, symbol: String? = nil, icon: NSImage? = nil, tint: NSColor = .labelColor, width: CGFloat, onTap: @escaping () -> Void) {
        self.title = title; self.tint = tint; self.onTap = onTap
        image = icon ?? symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular).applying(.init(paletteColors: [tint]))) }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 34))
        autoresizingMask = [.width]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        if hover {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 8, yRadius: 8).fill()
        }
        var x: CGFloat = 16
        if let image {
            let s = image.size
            image.draw(in: NSRect(x: x, y: (bounds.height - min(s.height, 16)) / 2, width: min(s.width, 16), height: min(s.height, 16)))
            x += 26
        }
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: tint, .paragraphStyle: para])
        text.draw(in: NSRect(x: x, y: (bounds.height - text.size().height) / 2, width: bounds.width - x - 14, height: text.size().height))
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
}

/// Collects rows top to bottom into one tab: every row keeps its own height, the tab is as tall as the rows are.
final class RowBuilder {
    let width: CGFloat
    private var views: [NSView] = []
    init(width: CGFloat) { self.width = width }

    func add(_ v: NSView) { views.append(v) }
    func header(_ t: String) { add(HeaderRowView(t, width: width)) }
    func hint(_ t: String) { add(HintRowView(text: t, width: width)) }
    func gap(_ h: CGFloat = 6) { add(NSView(frame: NSRect(x: 0, y: 0, width: width, height: h))) }

    @discardableResult
    func switchRow(_ title: String, _ hint: String? = nil, _ on: Bool, _ change: @escaping (Bool) -> Void) -> SwitchRowView {
        let row = SwitchRowView(title: title, subtitle: hint, on: on, width: width)
        row.onChange = change
        add(row)
        return row
    }

    @discardableResult
    func slider(_ title: String, low: String, high: String, range: ClosedRange<Double>, value: Double, format: @escaping (Double) -> String,
                onLive: ((Double) -> Void)? = nil, _ commit: @escaping (Double) -> Void) -> SliderRowView {
        let row = SliderRowView(title: title, low: low, high: high, range: range, value: value, width: width, format: format, onLive: onLive, onCommit: commit)
        add(row)
        return row
    }

    func action(_ title: String, symbol: String? = nil, icon: NSImage? = nil, tint: NSColor = .labelColor, _ tap: @escaping () -> Void) {
        add(ActionRowView(title: title, symbol: symbol, icon: icon, tint: tint, width: width, onTap: tap))
    }

    /// Wraps small views (the franchise chips) onto as many lines as they need.
    func flow(_ items: [NSView], spacing: CGFloat = 6) {
        let box = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        var x: CGFloat = 16, y: CGFloat = 0
        for v in items {
            if x + v.frame.width > width - 16, x > 16 { x = 16; y += v.frame.height + spacing }
            v.frame.origin = NSPoint(x: x, y: y)
            box.addSubview(v)
            x += v.frame.width + spacing
        }
        box.frame.size.height = (items.last.map { y + $0.frame.height } ?? 0) + 4
        add(box)
    }

    /// Lays equal tiles out in rows of `columns`.
    func grid(_ items: [NSView], columns: Int, cell: NSSize) {
        let box = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        let pad = (width - CGFloat(columns) * cell.width) / 2
        for (i, v) in items.enumerated() {
            v.frame = NSRect(x: pad + CGFloat(i % columns) * cell.width, y: CGFloat(i / columns) * cell.height, width: cell.width, height: cell.height)
            box.addSubview(v)
        }
        box.frame.size.height = CGFloat((items.count + columns - 1) / columns) * cell.height + 4
        add(box)
    }

    func finish() -> FlippedView {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        var y: CGFloat = 4
        for v in views {
            v.frame.origin = NSPoint(x: 0, y: y)
            v.frame.size.width = width
            root.addSubview(v)
            y += v.frame.height
        }
        root.frame.size.height = y + 10
        return root
    }
}

/// A big tappable row that opens a page: a coloured icon tile, a title, a live one-line summary and a chevron. With `master` it also
/// carries a switch that flips everything on the page at once (tapping anywhere else on the row opens the page).
final class NavRowView: NSView {
    static let height: CGFloat = 52
    override var isFlipped: Bool { true }
    private let summaryLabel = NSTextField(labelWithString: "")
    private var master: ToggleControl?
    private let onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    /// Recomputes the summary (and the master switch) from the app's state; called whenever the panel refreshes or a page closes.
    var refresh: (() -> Void)?

    init(title: String, symbol: String, color: NSColor, summary: String, width: CGFloat,
         master: (on: Bool, change: (Bool) -> Void)? = nil, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        let tile = NSView(frame: NSRect(x: 16, y: 11, width: 30, height: 30))
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 8
        tile.layer?.cornerCurve = .continuous
        tile.layer?.backgroundColor = color.cgColor
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold).applying(.init(paletteColors: [.white]))) {
            let v = NSImageView(frame: tile.bounds)
            v.image = img
            v.imageScaling = .scaleNone
            tile.addSubview(v)
        }
        addSubview(tile)
        let chevronW: CGFloat = 22
        var right = width - 16 - chevronW
        if let master {
            let t = ToggleControl(on: master.on)
            t.onChange = master.change
            t.frame.origin = NSPoint(x: right - ToggleControl.size.width - 6, y: (Self.height - ToggleControl.size.height) / 2)
            t.autoresizingMask = [.minXMargin]
            addSubview(t)
            self.master = t
            right = t.frame.minX - 6
        }
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 13.5, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.frame = NSRect(x: 58, y: 8, width: right - 58, height: 18)
        summaryLabel.stringValue = summary
        summaryLabel.font = .systemFont(ofSize: 11.5)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.frame = NSRect(x: 58, y: 27, width: right - 58, height: 15)
        [name, summaryLabel].forEach(addSubview)
        let chev = NSImageView(frame: NSRect(x: width - 16 - chevronW + 4, y: (Self.height - 14) / 2, width: 14, height: 14))
        chev.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.tertiaryLabelColor])))
        chev.imageScaling = .scaleNone
        chev.autoresizingMask = [.minXMargin]
        addSubview(chev)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        setAccessibilityValue(summary)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setSummary(_ s: String) { summaryLabel.stringValue = s; setAccessibilityValue(s) }
    func setMaster(on: Bool) { master?.setOn(on) }

    override func draw(_ dirtyRect: NSRect) {
        guard hover else { return }
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 10, yRadius: 10).fill()
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
}

/// The bar on top of a page: a Back button (named after where it goes) and the page's title in the middle.
final class BackBarView: NSView {
    static let height: CGFloat = 44
    override var isFlipped: Bool { true }
    private let titleLabel = NSTextField(labelWithString: "")
    private let backLabel = NSTextField(labelWithString: "Back")
    private let onBack: () -> Void
    private var hover = false { didSet { needsDisplay = true } }

    init(width: CGFloat, onBack: @escaping () -> Void) {
        self.onBack = onBack
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        let chev = NSImageView(frame: NSRect(x: 12, y: 14, width: 14, height: 16))
        chev.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [ToggleControl.ballRed])))
        chev.imageScaling = .scaleNone
        backLabel.font = .systemFont(ofSize: 13, weight: .medium)
        backLabel.textColor = ToggleControl.ballRed
        backLabel.lineBreakMode = .byTruncatingTail
        backLabel.frame = NSRect(x: 28, y: 12, width: 92, height: 18)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.frame = NSRect(x: 112, y: 12, width: width - 224, height: 19)
        titleLabel.autoresizingMask = [.width]
        [chev, backLabel, titleLabel].forEach(addSubview)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(title: String, parent: String) {
        titleLabel.stringValue = title
        backLabel.stringValue = parent
        setAccessibilityLabel("Back to \(parent)")
    }

    private var overBack = false
    override func draw(_ dirtyRect: NSRect) {
        if hover && overBack {
            NSColor.labelColor.withAlphaComponent(0.07).setFill()
            NSBezierPath(roundedRect: NSRect(x: 6, y: 7, width: 112, height: 30), xRadius: 8, yRadius: 8).fill()
        }
    }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let o = p.x < 120
        if o != overBack || !hover { overBack = o; hover = true; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hover = false; overBack = false }
    override func mouseUp(with event: NSEvent) { if convert(event.locationInWindow, from: nil).x < 120 { onBack() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onBack(); return true }
}
