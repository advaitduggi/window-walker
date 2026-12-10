import AppKit


/// One row of the Actions menu.
struct ActionItem {
    let id: String, icon: String, title: String, tip: String, shortcut: String?, toggle: Bool?
    let run: (_ shift: Bool) -> Void
}

/// The Actions popover: one opaque paper card, one line per item (icon, title, optional shortcut), hover tooltips for the explanation.
/// Arrow keys move, Return runs, Esc closes.
final class ActionsMenuView: NSView {
    var items: [ActionItem?] { didSet { resize(); needsDisplay = true } }
    var reload: (() -> Void)?, toggleInclude: (() -> Void)?, finish: (() -> Void)?
    private var sel = -1 { didSet { needsDisplay = true } }
    static let width: CGFloat = 250, rowH: CGFloat = 28, divH: CGFloat = 9, inset: CGFloat = 6
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var appearance: NSAppearance? { get { Theme.light } set {} }

    init(items: [ActionItem?]) {
        self.items = items
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(srgbRed: 0.94, green: 0.93, blue: 0.87, alpha: 1).cgColor   // opaque: nothing blurred behind the rows
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        resize()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func resize() { frame.size = NSSize(width: Self.width, height: Self.inset * 2 + items.reduce(0) { $0 + ($1 == nil ? Self.divH : Self.rowH) }) }
    private func rect(_ i: Int) -> NSRect {
        var y = Self.inset
        for (n, it) in items.enumerated() {
            let h = it == nil ? Self.divH : Self.rowH
            if n == i { return NSRect(x: Self.inset, y: y, width: Self.width - 2 * Self.inset, height: h) }
            y += h
        }
        return .zero
    }
    private func index(at p: NSPoint) -> Int? { items.indices.first { items[$0] != nil && rect($0).contains(p) } }
    private func toggleRect(_ r: NSRect) -> NSRect { NSRect(x: r.maxX - 38, y: r.midY - 8, width: 30, height: 16) }
    private func setTip(_ i: Int?) { toolTip = i.flatMap { items[$0]?.tip } }

    override func mouseMoved(with event: NSEvent) { let i = index(at: convert(event.locationInWindow, from: nil)); sel = i ?? -1; setTip(i) }
    override func mouseExited(with event: NSEvent) { sel = -1 }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = index(at: p), let it = items[i] else { return }
        if it.toggle != nil, toggleRect(rect(i)).insetBy(dx: -4, dy: -6).contains(p) { toggleInclude?(); reload?(); return }   // the switch on the row: flips, does not run
        run(it, shift: event.modifierFlags.contains(.shift))
    }
    private func run(_ it: ActionItem, shift: Bool) { finish?(); it.run(shift) }
    override func keyDown(with event: NSEvent) {
        let rows = items.indices.filter { items[$0] != nil }
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex(of: sel) ?? -1
        switch event.keyCode {
        case 125: sel = rows[(at + 1) % rows.count]; setTip(sel)
        case 126: sel = rows[(at <= 0 ? rows.count : at) - 1]; setTip(sel)
        case 36, 76: if sel >= 0, let it = items[sel] { run(it, shift: event.modifierFlags.contains(.shift)) }
        case 53: finish?()
        case 49 where sel >= 0 && items[sel]?.toggle != nil: toggleInclude?(); reload?()   // Space flips the switch of the highlighted row
        default: super.keyDown(with: event)
        }
    }
    override func cancelOperation(_ sender: Any?) { finish?() }

    override func draw(_ dirtyRect: NSRect) {
        Theme.paintCard(in: bounds, fill: NSColor.white.withAlphaComponent(0.45), stroke: Theme.headerStroke, radius: 10)
        for (i, it) in items.enumerated() {
            let r = rect(i)
            guard let it else {
                Theme.plum.withAlphaComponent(0.22).setFill(); NSRect(x: r.minX + 6, y: r.midY, width: r.width - 12, height: 1).fill(); continue
            }
            if i == sel { NSColor.white.withAlphaComponent(0.75).setFill(); NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill() }
            if let img = NSImage(systemSymbolName: it.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [ToggleControl.ballRed]))) {
                img.draw(at: NSPoint(x: r.minX + 8, y: r.midY - img.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
            }
            let tw = r.width - 36 - (it.toggle != nil ? 44 : 0)
            (it.title as NSString).draw(in: NSRect(x: r.minX + 32, y: r.midY - 8, width: tw, height: 17),
                withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(srgbRed: 0.17, green: 0.14, blue: 0.19, alpha: 0.92)])
            if let sc = it.shortcut {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.inkSoft]
                let w = (sc as NSString).size(withAttributes: a).width
                (sc as NSString).draw(at: NSPoint(x: r.maxX - 8 - w, y: r.midY - 8), withAttributes: a)
            }
            if let on = it.toggle {   // "include my edits": a small switch
                let t = toggleRect(r)
                (on ? ToggleControl.ballRed : NSColor(srgbRed: 0.17, green: 0.14, blue: 0.19, alpha: 0.28)).setFill()
                NSBezierPath(roundedRect: t, xRadius: 8, yRadius: 8).fill()
                NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: on ? t.maxX - 14 : t.minX + 2, y: t.minY + 2, width: 12, height: 12)).fill()
            }
        }
    }
}

/// A menu item that runs a closure.
final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

/// The status line under the tool row: one line of monospaced text (the dialogue, sync results, group messages).
final class DialogueView: NSView {
    var text = "" { didSet { needsDisplay = true; toolTip = text.isEmpty ? nil : text } }   // one line, truncated; the tooltip has the full text
    var action: String? { didSet { needsDisplay = true } }                                 // a link at the right end ("Undo", "Reset to Auto")
    var onAction: (() -> Void)?
    override var isFlipped: Bool { true }
    private var actionW: CGFloat { action.map { CGFloat($0.count) * 6.8 + 10 } ?? 0 }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: NSRect(x: 0, y: 1, width: max(bounds.width - actionW - 6, 0), height: bounds.height),
            withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: Theme.inkSoft, .paragraphStyle: p])
        if let a = action {
            (a as NSString).draw(at: NSPoint(x: bounds.width - actionW, y: 1), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .heavy), .foregroundColor: NSColor(srgbRed: 0.05, green: 0.50, blue: 0.55, alpha: 1), .underlineStyle: NSUnderlineStyle.single.rawValue])
        }
    }
    override func mouseDown(with event: NSEvent) {
        if action != nil, convert(event.locationInWindow, from: nil).x >= bounds.width - actionW - 4 { onAction?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}


/// The animation picker: a film strip of little pictures, one per animation the Pokémon's pack carries, each cut from its own file and
/// named in the sprite's own words. Scroll it sideways (a mouse wheel works too) and tap a frame to play it; the playing one is lit.
final class FilmStripView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private let scroll = NSScrollView()
    private let doc = NSView()
    private var tiles: [(key: String, view: FilmTile)] = []
    var onPick: ((String) -> Void)?
    var onReorder: ((Int, Int) -> Void)?   // (from, to): a picture was dragged to another place
    var onGhost: ((String) -> Void)?       // Alt-click on a tile: lay that animation over the others (the animation strip only)
    var onSelect: ((String, NSEvent.ModifierFlags) -> Void)?   // the animation strip: click selects one, Cmd toggles, Shift selects a range
    var onHover: ((String, Bool) -> Void)?                     // the pointer rests on a tile: it plays its animation
    var onContext: ((String, FilmTile, NSEvent) -> Void)?      // right-click on a tile
    var onDouble: ((String) -> Void)?                          // double-click on a tile
    private var selected: Set<String> = [], customKeys: Set<String> = [], dirtyKeys: Set<String> = []
    var fitMarks: [String: String] = [:]   // animations the solver shrank or lowered to fit the bar (marker on the tile)
    func setGroup(_ keys: Set<String>) { selected = keys; for (k, t) in tiles { t.isSelected = keys.contains(k) } }
    func setMarks(custom: Set<String>, dirty: Set<String>) { customKeys = custom; dirtyKeys = dirty; for (k, t) in tiles { t.isCustom = custom.contains(k); t.isDirty = dirty.contains(k) } }
    func setPlayImage(_ key: String, _ img: CGImage?) { tiles.first { $0.key == key }?.view.playImage = img }
    var keys: [String] { tiles.map(\.key) }
    private var ghosted: Set<String> = []
    func setGhosts(_ keys: Set<String>) { ghosted = keys; for (k, t) in tiles { t.ghostOn = keys.contains(k) } }
    static let maxTileW: CGFloat = 58, minTileW: CGFloat = 30, gap: CGFloat = 5
    private(set) var tileW: CGFloat = 58
    /// The frame timeline fits its tiles to the strip (down to `minTileW`, where a tile is a picture only); only beyond that does it scroll.
    var fitsWidth = false
    var tileReady = false                 // the pictures handed in are pre-rendered at tile size (true scale, bottom aligned): tiles draw them 1:1
    var onTileWidth: (() -> Void)?        // the tiles were re-fitted to a new strip width
    var relNotes: [String: String] = [:]
    private let edgeStart = TrimBracket(isStart: true), edgeStop = TrimBracket(isStart: false)   // pinned at the strip's edge for a bracket that is out of view
    var padX: CGFloat = 0                      // room left and right of the tiles (the frame timeline keeps its brackets inside it)
    var onMoved: (() -> Void)?                 // the strip scrolled or was rebuilt: whatever floats over a tile follows
    var onTrimBegin: (() -> Void)?             // a start / stop bracket was grabbed
    var onTrim: ((Int, Int) -> Void)?          // (start, stop) picture indices after a bracket moved
    /// The played stretch of the frame timeline; nil = no brackets (the animation strip).
    var trim: (start: Int, end: Int)? { didSet { layoutBrackets() } }
    private let startBracket = TrimBracket(isStart: true), stopBracket = TrimBracket(isStart: false)

    override init(frame: NSRect) {
        super.init(frame: frame)
        doc.wantsLayer = true
        scroll.documentView = doc
        scroll.drawsBackground = false; scroll.hasHorizontalScroller = false; scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder; scroll.horizontalScrollElasticity = .allowed; scroll.verticalScrollElasticity = .none
        addSubview(scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.onMoved?(); self?.updateEdgeMarkers() }
        setUpEdgeMarkers()
        for b in [startBracket, stopBracket] {
            b.isHidden = true; doc.addSubview(b); b.tip = b.isStart ? Tips.trimStart : Tips.trimStop
            b.onBegin = { [weak self] in self?.onTrimBegin?() }
            b.onDrag = { [weak self, weak b] x in
                guard let self, let b, let t = self.trim, !self.tiles.isEmpty else { return }
                let step = self.tileW + Self.gap, last = self.tiles.count - 1
                var s = t.start, e = t.end
                if b.isStart { s = min(max(Int(((x - self.padX) / step).rounded()), 0), e) }
                else { e = min(max(Int(((x - self.padX - self.tileW) / step).rounded()), s), last) }
                guard s != t.start || e != t.end else { return }
                self.trim = (s, e); self.onTrim?(s, e)
            }
        }
    }

    /// Edge markers: a cut-off bracket pinned at the strip's visible edge for a bracket that has scrolled out of view; a click brings the real one into view.
    private func setUpEdgeMarkers() {
        for (m, real) in [(edgeStart, startBracket), (edgeStop, stopBracket)] {
            m.isHidden = true; addSubview(m)
            m.tip = real.isStart ? Tips.trimStart : Tips.trimStop
            m.onBegin = { [weak self, weak real] in
                guard let self, let real else { return }
                let v = self.scroll.contentView, f = real.frame
                v.scroll(to: NSPoint(x: max(0, min(f.midX - v.bounds.width / 2, self.doc.frame.width - v.bounds.width)), y: 0))
                self.scroll.reflectScrolledClipView(v)
            }
        }
    }
    private func updateEdgeMarkers() {
        let vis = scroll.contentView.bounds
        for (m, real) in [(edgeStart, startBracket), (edgeStop, stopBracket)] {
            guard !real.isHidden, trim != nil else { m.isHidden = true; continue }
            let f = real.frame
            if f.maxX < vis.minX + 2 { m.frame = NSRect(x: 0, y: 0, width: TrimBracket.width, height: 50); m.isHidden = false }
            else if f.minX > vis.maxX - 2 { m.frame = NSRect(x: bounds.width - TrimBracket.width, y: 0, width: TrimBracket.width, height: 50); m.isHidden = false }
            else { m.isHidden = true }
            if !m.isHidden { addSubview(m, positioned: .above, relativeTo: nil) }
        }
    }

    /// Scrolls so both brackets are in view when they fit, else the selected picture.
    func revealBrackets(selected key: String) {
        guard let t = trim, tiles.indices.contains(t.start), tiles.indices.contains(t.end) else { select(key); return }
        let vis = scroll.contentView.bounds
        let l = tiles[t.start].view.frame.minX - TrimBracket.width, r = tiles[t.end].view.frame.maxX + TrimBracket.width
        if l >= vis.minX, r <= vis.maxX { return }
        if r - l <= vis.width { scroll.contentView.scroll(to: NSPoint(x: max(0, min(l, doc.frame.width - vis.width)), y: 0)); scroll.reflectScrolledClipView(scroll.contentView) }
        else { select(key) }
    }

    /// The two brackets sit on the left edge of the first played tile and the right edge of the last one.
    private func layoutBrackets() {
        guard let t = trim, !tiles.isEmpty else { startBracket.isHidden = true; stopBracket.isHidden = true; return }
        let s = min(max(t.start, 0), tiles.count - 1), e = min(max(t.end, s), tiles.count - 1), step = tileW + Self.gap
        startBracket.frame = NSRect(x: padX + CGFloat(s) * step - 3, y: 0, width: TrimBracket.width, height: 50)
        stopBracket.frame = NSRect(x: padX + CGFloat(e) * step + tileW - 9, y: 0, width: TrimBracket.width, height: 50)
        for b in [startBracket, stopBracket] { b.isHidden = false; doc.addSubview(b, positioned: .above, relativeTo: nil) }
        updateEdgeMarkers()
    }

    /// A tile's frame in this strip's superview (nil when there is none), so something can float above it.
    func tileRect(_ i: Int) -> NSRect? {
        guard tiles.indices.contains(i), let sv = superview else { return nil }
        return doc.convert(tiles[i].view.frame, to: sv)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout(); scroll.frame = bounds; doc.frame.size.height = bounds.height
        if fitsWidth, !tiles.isEmpty, abs(fittedTileWidth() - tileW) > 0.01 { applyTileWidth() }
    }

    private func fittedTileWidth() -> CGFloat {
        guard fitsWidth, !tiles.isEmpty, bounds.width > 0 else { return Self.maxTileW }
        let n = CGFloat(tiles.count)
        return min(Self.maxTileW, max(Self.minTileW, floor((bounds.width - 2 * padX - Self.gap * (n - 1)) / n)))
    }

    /// Lays the tiles out at the current tile width (and the brackets, and the scroll area).
    private func applyTileWidth() {
        tileW = fittedTileWidth()
        var x = padX
        for (_, t) in tiles { t.frame = NSRect(x: x, y: 0, width: tileW, height: 50); t.showsTitle = tileW > 36; x += tileW + Self.gap }
        doc.frame = NSRect(x: 0, y: 0, width: max(x - Self.gap + padX, bounds.width), height: 50)
        layoutBrackets(); onMoved?(); onTileWidth?()
    }

    /// The picture box inside a tile for `count` tiles at the width they will have (5 pt padding, 19 pt for the title below).
    func tileBox(count: Int) -> NSSize {
        var w = Self.maxTileW
        if fitsWidth, count > 0, bounds.width > 0 { w = min(Self.maxTileW, max(Self.minTileW, floor((bounds.width - 2 * padX - Self.gap * CGFloat(count - 1)) / CGFloat(count)))) }
        return NSSize(width: w - 10, height: 31)
    }

    /// New pictures (and size notes) for existing tiles; nothing is rebuilt.
    func setImages(_ images: [String: CGImage], notes: [String: String]) {
        relNotes = notes
        for (k, t) in tiles { if let i = images[k] { t.image = i }; t.relNote = notes[k] }
    }

    func set(_ items: [(title: String, key: String, image: CGImage?)], current: String) {
        tiles.forEach { $0.view.removeFromSuperview() }
        tiles = []
        tileW = items.isEmpty ? Self.maxTileW : (fitsWidth && bounds.width > 0 ? min(Self.maxTileW, max(Self.minTileW, floor((bounds.width - 2 * padX - Self.gap * CGFloat(items.count - 1)) / CGFloat(items.count)))) : Self.maxTileW)
        var x: CGFloat = padX
        for it in items {
            let t = FilmTile(title: it.title, image: it.image)
            t.ready = tileReady; t.relNote = relNotes[it.key]
            t.showsTitle = tileW > 36
            t.frame = NSRect(x: x, y: 0, width: tileW, height: 50)
            t.onTap = { [weak self] in self?.onPick?(it.key) }
            if onSelect != nil {
                t.ghostOn = ghosted.contains(it.key); t.isSelected = selected.contains(it.key); t.isCustom = customKeys.contains(it.key); t.isDirty = dirtyKeys.contains(it.key)
                t.onTapMods = { [weak self] mods in
                    if mods.contains(.option), let g = self?.onGhost { g(it.key) } else { self?.onSelect?(it.key, mods) }
                }
                t.onHover = { [weak self] on in self?.onHover?(it.key, on) }
                t.onDouble = { [weak self] in self?.onDouble?(it.key) }
            }
            t.onContext = { [weak self, weak t] e in if let t { self?.onContext?(it.key, t, e) } }
            t.fitNote = fitMarks[it.key]
            t.tip = onReorder != nil ? Tips.frameTile(it.title) : Tips.animationTile(it.title)
            if onReorder != nil { t.onDrag = { [weak self, weak t] e, ended in if let t { self?.drag(t, e, ended) } } }
            doc.addSubview(t); tiles.append((it.key, t)); x += tileW + Self.gap
        }
        doc.frame = NSRect(x: 0, y: 0, width: max(x - Self.gap + padX, bounds.width), height: 50)
        select(current)
        layoutBrackets(); onMoved?()
    }

    private func drag(_ t: FilmTile, _ e: NSEvent, _ ended: Bool) {
        guard let from = tiles.firstIndex(where: { $0.view === t }) else { return }
        let x = doc.convert(e.locationInWindow, from: nil).x
        let step = tileW + Self.gap
        if !ended {
            doc.addSubview(t, positioned: .above, relativeTo: nil)
            t.frame.origin.x = min(max(x - tileW / 2, padX), padX + CGFloat(tiles.count - 1) * step)
            t.alphaValue = 0.85
            return
        }
        let to = min(max(Int(((x - padX) / step).rounded(.down)), 0), tiles.count - 1)
        t.frame.origin.x = padX + CGFloat(from) * step
        t.alphaValue = 1
        if to != from { onReorder?(from, to) }
    }

    /// Pictures outside the played stretch are faint.
    func setDimmed(_ outside: (String) -> Bool) { for (k, t) in tiles { t.alphaValue = outside(k) ? 0.4 : 1 } }

    func select(_ key: String) {
        for (k, t) in tiles { t.isOn = k == key }
        if let t = tiles.first(where: { $0.key == key })?.view {
            let vis = scroll.contentView.bounds
            if t.frame.minX < vis.minX || t.frame.maxX > vis.maxX {
                scroll.contentView.scroll(to: NSPoint(x: max(0, min(t.frame.midX - vis.width / 2, doc.frame.width - vis.width)), y: 0))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {   // a plain mouse wheel scrolls the strip sideways
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            let v = scroll.contentView
            let x = max(0, min(v.bounds.origin.x - event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8), max(doc.frame.width - v.bounds.width, 0)))
            v.scroll(to: NSPoint(x: x, y: 0)); scroll.reflectScrolledClipView(v)
        } else { super.scrollWheel(with: event) }
    }
}

final class FilmTile: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private let title: String
    var image: CGImage? { didSet { needsDisplay = true } }
    var ready = false                      // `image` is already tile-sized and aligned
    var relNote: String?                   // "Shown at 126% of Walk"
    var showsTitle = true { didSet { if showsTitle != oldValue { needsDisplay = true } } }   // a narrow tile is a picture only
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true } } }          // the one showing
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }   // part of the selection edits are applied to
    var isCustom = false { didSet { if isCustom != oldValue { needsDisplay = true } } }      // changed by hand (teal dot); otherwise the app fitted it
    var isDirty = false { didSet { if isDirty != oldValue { needsDisplay = true } } }         // edited and not saved yet (orange dot)
    var ghostOn = false { didSet { if ghostOn != oldValue { needsDisplay = true } } }        // laid over the others (Alt-click)
    var playImage: CGImage? { didSet { needsDisplay = true } }                               // the hover preview's current picture
    var onTap: (() -> Void)?
    var onTapMods: ((NSEvent.ModifierFlags) -> Void)?   // the animation strip: click / Cmd / Shift / Alt
    var onContext: ((NSEvent) -> Void)?                 // right-click: the tile's menu
    var onDouble: (() -> Void)?                         // double-click: back to Auto
    var onHover: ((Bool) -> Void)?
    var fitNote: String? { didSet { needsDisplay = true } }   // set when Sync had to shrink or lower this animation to fit the bar
    override func tipText(at p: NSPoint) -> String? {
        if let n = fitNote, p.x > bounds.width - 16, p.y > bounds.height - 16 { return Tips.fitMark(n) }
        if p.x < 14, p.y < 14, isDirty { return Tips.tileDirty }
        if p.x > bounds.width - 14, p.y < 14, isCustom { return Tips.tileCustom }
        if let n = relNote { return tip.map { $0 + " · " + n } ?? n }
        return tip
    }
    private var hover = false { didSet { needsDisplay = true } }

    init(title: String, image: CGImage?) {
        self.title = title; self.image = image
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        let cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        let teal = NSColor(srgbRed: 0.10, green: 0.62, blue: 0.68, alpha: 1)
        ink.setFill(); PixelShape.block(bounds, notch: 3).fill()
        (isOn ? ToggleControl.ballRed : NSColor(srgbRed: 0.30, green: 0.21, blue: 0.25, alpha: hover ? 1 : 0.92)).setFill()
        PixelShape.block(bounds.insetBy(dx: 2, dy: 2), notch: 2).fill()
        if let img = playImage ?? image {
            let box = NSRect(x: 5, y: 5, width: bounds.width - 10, height: bounds.height - 19)
            let sc = ready ? 1 : min(box.width / CGFloat(img.width), box.height / CGFloat(img.height))
            let sz = ready ? box.size : NSSize(width: CGFloat(img.width) * sc, height: CGFloat(img.height) * sc)
            NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                .draw(in: NSRect(x: box.midX - sz.width / 2, y: box.maxY - sz.height, width: sz.width, height: sz.height), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        }
        if isSelected {   // selected: a clear teal frame; the one showing (red face) has the strongest, a white inner line
            teal.setStroke()
            let b = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.stroke()
            if isOn { NSColor.white.setStroke(); let w = NSBezierPath(rect: bounds.insetBy(dx: 3.5, dy: 3.5)); w.lineWidth = 1; w.stroke() }
        }
        if hover, onContext != nil, onTapMods != nil {   // three dots at the top: right-click opens this tile's menu
            cream.withAlphaComponent(0.85).setFill()
            for i in -1...1 { NSRect(x: bounds.midX - 1 + CGFloat(i) * 5, y: 4, width: 2, height: 2).fill() }
        }
        if ghostOn { teal.setFill(); NSRect(x: 6, y: bounds.height - 16, width: bounds.width - 12, height: 2).fill() }
        if isDirty { NSColor.systemOrange.setFill(); PixelShape.block(NSRect(x: 4, y: 4, width: 7, height: 7), notch: 1).fill() }
        if isCustom { teal.setFill(); PixelShape.block(NSRect(x: bounds.width - 11, y: 4, width: 7, height: 7), notch: 1).fill(); cream.setFill(); NSRect(x: bounds.width - 9, y: 6, width: 3, height: 3).fill() }
        if fitNote != nil {   // a small amber corner square: this animation was auto-adjusted to fit the bar
            NSColor(srgbRed: 0.98, green: 0.70, blue: 0.15, alpha: 1).setFill(); PixelShape.block(NSRect(x: bounds.width - 12, y: bounds.height - 13, width: 8, height: 8), notch: 1).fill()
        }
        guard showsTitle else { return }
        let t = NSAttributedString(string: title.uppercased(), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy), .foregroundColor: cream.withAlphaComponent(isOn ? 1 : 0.85)])
        var x = bounds.midX - t.size().width / 2
        if t.size().width > bounds.width - 6 { x = 3 }
        t.draw(at: NSPoint(x: x, y: bounds.height - 14))
    }
    override func mouseEntered(with event: NSEvent) { hover = true; onHover?(true) }
    override func mouseExited(with event: NSEvent) { hover = false; onHover?(false) }
    var onDrag: ((NSEvent, Bool) -> Void)?   // (event, ended): dragging a tile to another place in the strip
    private var downAt: NSPoint?
    private var didDrag = false
    override func mouseDown(with event: NSEvent) { downAt = event.locationInWindow; didDrag = false }
    override func mouseDragged(with event: NSEvent) {
        guard onDrag != nil, let d = downAt else { return }
        if !didDrag, abs(event.locationInWindow.x - d.x) + abs(event.locationInWindow.y - d.y) < 5 { return }
        didDrag = true
        onDrag?(event, false)
    }
    override func mouseUp(with event: NSEvent) {
        if didDrag { didDrag = false; onDrag?(event, true); return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { if let m = onTapMods { m(event.modifierFlags) } else { onTap?() }; if event.clickCount == 2 { onDouble?() } }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { if let m = onTapMods { m([]) } else { onTap?() }; return true }
}

/// A pixel-art toggle in the red of the pokéball: a stepped-corner block with a tiny menu bar icon and a label that lights up when on.
final class PixelToggle: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private let label: String
    var isOn = true { didSet { needsDisplay = true } }
    var symbol: String? { didSet { needsDisplay = true } }   // icon-only: the label stays as the accessibility label
    var onTap: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }

    init(label: String) {
        self.label = label
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func block(_ r: NSRect, notch: CGFloat = 3) -> NSBezierPath {   // a rectangle with the corners cut in square steps
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX + notch, y: r.minY)); p.line(to: NSPoint(x: r.maxX - notch, y: r.minY))
        p.line(to: NSPoint(x: r.maxX - notch, y: r.minY + notch)); p.line(to: NSPoint(x: r.maxX, y: r.minY + notch))
        p.line(to: NSPoint(x: r.maxX, y: r.maxY - notch)); p.line(to: NSPoint(x: r.maxX - notch, y: r.maxY - notch))
        p.line(to: NSPoint(x: r.maxX - notch, y: r.maxY)); p.line(to: NSPoint(x: r.minX + notch, y: r.maxY))
        p.line(to: NSPoint(x: r.minX + notch, y: r.maxY - notch)); p.line(to: NSPoint(x: r.minX, y: r.maxY - notch))
        p.line(to: NSPoint(x: r.minX, y: r.minY + notch)); p.line(to: NSPoint(x: r.minX + notch, y: r.minY + notch))
        p.close(); return p
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        ink.setFill(); block(bounds).fill()
        let face = bounds.insetBy(dx: 2, dy: 2)
        (isOn ? ToggleControl.ballRed : NSColor(srgbRed: 0.35, green: 0.28, blue: 0.30, alpha: hover ? 0.95 : 0.8)).setFill()
        block(face, notch: 2).fill()
        NSColor.white.withAlphaComponent(isOn ? 0.35 : 0.12).setFill()   // a highlight along the top, like a pixel button
        NSRect(x: face.minX + 3, y: face.minY + 2, width: face.width - 6, height: 2).fill()
        let cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: isOn ? 1 : 0.65)
        cream.setFill()
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .heavy).applying(NSImage.SymbolConfiguration(paletteColors: [cream]))) {
            img.draw(in: NSRect(x: face.midX - img.size.width / 2, y: face.midY - img.size.height / 2, width: img.size.width, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        let t = NSAttributedString(string: label, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .heavy), .foregroundColor: cream, .kern: 1])
        t.draw(at: NSPoint(x: face.midX - t.size().width / 2, y: face.midY - t.size().height / 2))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
}

/// A vertical pixel slider: a stack of square red blocks that fill from the bottom, a blocky knob, the value above and a label below.
final class PixelSlider: TipView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private let label: String
    private let range: ClosedRange<Double>
    /// A wider range accepted when a value is typed or set from outside (the scale stays `range`); nil = `range`.
    var typeRange: ClosedRange<Double>?
    var unit: String? { didSet { needsDisplay = true } }      // a small unit after the value ("pt")
    var fitDot: Bool? { didSet { needsDisplay = true } }      // green: the shown animation satisfies the settings; orange: it does not; nil: no dot
    var state: String? { didSet { needsDisplay = true } }    // "AUTO" (the app fitted it, filled pill) or "CUSTOM" (changed by hand, outline pill; a click resets to Auto)
    var onStateTap: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var accessText: String?
    private var headH: CGFloat { 20 }
    private var pillH: CGFloat { state == nil ? 0 : 15 }
    private var pillRect: NSRect { NSRect(x: bounds.midX - 22, y: bounds.height - 14, width: 44, height: 12) }
    var value: Double { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private static let step: CGFloat = 8       // one block plus its gap

    private let tint: NSColor
    private var editor: NSTextField?
    private var clickAway: Any?

    init(label: String, range: ClosedRange<Double>, tint: NSColor = ToggleControl.ballRed) {
        self.label = label; self.range = range; self.tint = tint; self.value = range.lowerBound
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.slider); setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var trackRect: NSRect { NSRect(x: bounds.midX - 8, y: headH + 2, width: 16, height: max(bounds.height - headH - 2 - 20 - pillH, 20)) }
    private var count: Int { max(Int(trackRect.height / Self.step), 2) }
    private var fraction: Double { min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1) }

    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        let tr = trackRect, n = count
        let lit = Int((fraction * Double(n)).rounded())
        for i in 0..<n {   // i = 0 is the bottom block
            let y = tr.maxY - CGFloat(i + 1) * Self.step + 1
            let r = NSRect(x: tr.minX, y: y, width: tr.width, height: Self.step - 2)
            ink.setFill(); r.insetBy(dx: -1, dy: -1).fill()
            if i < lit {
                tint.withAlphaComponent(0.55 + 0.45 * CGFloat(i + 1) / CGFloat(n)).setFill(); r.fill()
                NSColor.white.withAlphaComponent(0.3).setFill(); NSRect(x: r.minX + 2, y: r.minY + 1, width: r.width - 4, height: 1).fill()
            } else {
                NSColor(srgbRed: 0.93, green: 0.88, blue: 0.80, alpha: 0.9).setFill(); r.fill()
            }
        }
        let ky = tr.maxY - CGFloat(fraction) * (tr.height - Self.step) - Self.step   // the knob sits on the top lit block
        let knob = NSRect(x: tr.minX - 5, y: ky - 1, width: tr.width + 10, height: Self.step + 2)
        ink.setFill(); knob.insetBy(dx: -2, dy: -2).fill()
        NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).setFill(); knob.fill()
        tint.setFill(); NSRect(x: knob.minX + 3, y: knob.midY - 1, width: knob.width - 6, height: 2).fill()
        let cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        let v = NSMutableAttributedString(string: value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .heavy), .foregroundColor: cream])
        if let unit { v.append(NSAttributedString(string: unit, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 7, weight: .heavy), .foregroundColor: cream.withAlphaComponent(0.7)])) }
        let vx = bounds.midX - v.size().width / 2
        v.draw(at: NSPoint(x: vx, y: 3))
        if let ok = fitDot {   // left of the value: green = within the settings, orange = not
            (ok ? NSColor(srgbRed: 0.35, green: 0.82, blue: 0.45, alpha: 1) : NSColor.systemOrange).setFill()
            let d = NSRect(x: max(vx - 9, 1), y: 7, width: 6, height: 6)
            ink.setFill(); NSBezierPath(ovalIn: d.insetBy(dx: -1.5, dy: -1.5)).fill()
            (ok ? NSColor(srgbRed: 0.35, green: 0.82, blue: 0.45, alpha: 1) : NSColor.systemOrange).setFill(); NSBezierPath(ovalIn: d).fill()
        }
        let l = NSAttributedString(string: label, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy), .foregroundColor: NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.85), .kern: 1])
        l.draw(at: NSPoint(x: bounds.midX - l.size().width / 2, y: bounds.height - 15 - pillH))
        if let state {
            let custom = state == "CUSTOM", r = pillRect
            let teal = NSColor(srgbRed: 0.45, green: 0.90, blue: 0.92, alpha: 1)
            if custom { teal.setStroke(); let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3); p.lineWidth = 1; p.stroke() }
            else { cream.withAlphaComponent(0.9).setFill(); NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill() }
            let t = NSAttributedString(string: state, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 7, weight: .heavy), .foregroundColor: custom ? teal : ink])
            t.draw(at: NSPoint(x: r.midX - t.size().width / 2, y: r.midY - t.size().height / 2))
        }
    }

    private func set(from event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil), tr = trackRect
        let f = 1 - min(max((p.y - tr.minY) / tr.height, 0), 1)
        let n = Double(count)
        let v = range.lowerBound + (f * n).rounded() / n * (range.upperBound - range.lowerBound)
        let r = (v * 10).rounded() / 10   // 0.1 steps (size and height are stored to a tenth; a whole-point round shifted a fitted buddy)
        if r != value { value = r; onChange?(r) }
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if state == "CUSTOM", pillRect.insetBy(dx: -4, dy: -3).contains(p) { onStateTap?(); return }   // the CUSTOM pill: back to Auto
        if p.y < 20 { beginTyping(); return }   // click the number to type an exact value
        set(from: event)
    }
    override func mouseDragged(with event: NSEvent) { if editor == nil { set(from: event) } }

    private func beginTyping() {
        guard editor == nil else { return }
        let f = NSTextField(frame: NSRect(x: 2, y: 1, width: bounds.width - 4, height: 18))
        f.stringValue = value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value)
        f.font = .monospacedSystemFont(ofSize: 11, weight: .heavy); f.alignment = .center
        f.isBezeled = false; f.focusRingType = .none; f.drawsBackground = true
        f.backgroundColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1); f.textColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        f.target = self; f.action = #selector(typed(_:)); f.delegate = self
        addSubview(f); editor = f
        clickAway = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in   // a click anywhere else commits what was typed
            guard let self, let f = self.editor else { return e }
            if !f.bounds.contains(f.convert(e.locationInWindow, from: nil)) { self.typed(f) }
            return e
        }
        window?.makeFirstResponder(f)
        (f.currentEditor() as? NSTextView)?.selectAll(nil)   // (selectText would restart the edit and end it at once)
    }
    func controlTextDidEndEditing(_ n: Notification) { if let f = n.object as? NSTextField, f === editor { typed(f) } }   // clicking away commits too
    @objc private func typed(_ f: NSTextField) {
        guard f === editor else { return }
        if let v = Double(f.stringValue.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) {
            let tr = typeRange ?? range, c = (min(max(v, tr.lowerBound), tr.upperBound) * 10).rounded() / 10
            if c != value { value = c; onChange?(c) }
        }
        if let m = clickAway { NSEvent.removeMonitor(m); clickAway = nil }
        f.removeFromSuperview(); editor = nil; needsDisplay = true
        window?.makeFirstResponder(nil)
    }
    override func mouseEntered(with event: NSEvent) { hover = true; onHover?(true) }
    override func mouseExited(with event: NSEvent) { hover = false; onHover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityValue() -> Any? { accessText ?? "\(Int(value))" }
    override func tipText(at p: NSPoint) -> String? {
        if state == "CUSTOM", pillRect.insetBy(dx: -4, dy: -3).contains(p) { return Tips.customSize }
        return tip
    }
}

/// The forward marker at the top left of the stage, cut from the same cloth as the BAR toggle: a small stepped-corner block reading FORWARD
/// with a crisp red pixel arrow that points the way the buddy travels along the bar (right, or left when Flip Direction is on).
final class PixelCompass: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    var forwardEast = true { didSet { if forwardEast != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        // Quiet on purpose: small cream lettering and a slim arrow straight on the sky, no plate, a touch of shadow for legibility.
        let cream = NSColor(srgbRed: 0.99, green: 0.96, blue: 0.88, alpha: 0.82)
        let t = NSAttributedString(string: "FORWARD", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 8, weight: .bold), .foregroundColor: cream, .kern: 1.2])
        let east = forwardEast, my = bounds.midY.rounded()
        let tx = east ? CGFloat(0) : bounds.width - t.size().width
        t.draw(at: NSPoint(x: tx, y: my - t.size().height / 2))
        // a slim pixel arrow after (or before) the word: 1 px shaft, a small head
        func arrow(dx: CGFloat, dy: CGFloat) {
            let ax = (east ? t.size().width + 6 : bounds.width - t.size().width - 6 - 14) + dx
            NSRect(x: ax + (east ? 0 : 4), y: my - 0.5 + dy, width: 16, height: 1).fill()
            for i in 0..<3 {
                let h = CGFloat(3 - i) * 2 - 1   // a slim three-step head
                NSRect(x: east ? ax + 16 + CGFloat(i) : ax + 3 - CGFloat(i), y: my - h / 2 + dy, width: 1, height: h).fill()
            }
        }
        ToggleControl.ballRed.setFill(); arrow(dx: 0, dy: 0)
    }
}

/// Pixel shapes shared by the stage's controls.
enum PixelShape {
    /// A rectangle with its corners cut in square steps.
    static func block(_ r: NSRect, notch: CGFloat = 3) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX + notch, y: r.minY)); p.line(to: NSPoint(x: r.maxX - notch, y: r.minY))
        p.line(to: NSPoint(x: r.maxX - notch, y: r.minY + notch)); p.line(to: NSPoint(x: r.maxX, y: r.minY + notch))
        p.line(to: NSPoint(x: r.maxX, y: r.maxY - notch)); p.line(to: NSPoint(x: r.maxX - notch, y: r.maxY - notch))
        p.line(to: NSPoint(x: r.maxX - notch, y: r.maxY)); p.line(to: NSPoint(x: r.minX + notch, y: r.maxY))
        p.line(to: NSPoint(x: r.minX + notch, y: r.maxY - notch)); p.line(to: NSPoint(x: r.minX, y: r.maxY - notch))
        p.line(to: NSPoint(x: r.minX, y: r.minY + notch)); p.line(to: NSPoint(x: r.minX + notch, y: r.minY + notch))
        p.close(); return p
    }
}

/// A small pixel button with a chevron: the arrows either side of the animation strip.
final class PixelArrow: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private let right: Bool
    var onTap: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    init(pointsRight: Bool) {
        right = pointsRight
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(pointsRight ? "Next animation" : "Previous animation")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1).setFill(); PixelShape.block(bounds, notch: 3).fill()
        (pressed ? NSColor(srgbRed: 0.75, green: 0.12, blue: 0.14, alpha: 1) : (hover ? NSColor(srgbRed: 1, green: 0.28, blue: 0.28, alpha: 1) : ToggleControl.ballRed)).setFill()
        PixelShape.block(bounds.insetBy(dx: 2, dy: 2), notch: 2).fill()
        NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).setFill()
        let cx = bounds.midX, cy = bounds.midY
        for i in 0..<4 {   // a chevron in 2 pt blocks
            let x = right ? cx - 4 + CGFloat(i) * 2 : cx + 2 - CGFloat(i) * 2
            let h = CGFloat(4 - i) * 2
            NSRect(x: x, y: cy - h + 1, width: 2, height: h * 2 - 2 + 1).fill()
        }
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) { let inside = bounds.contains(convert(event.locationInWindow, from: nil)); pressed = false; if inside { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
}


/// A small clock-face dial for the speed: a pixel clock with a tick at every step and a red hand that points to the chosen one. Click or
/// drag round the face; the hand snaps to a tick (and clicks the trackpad). The name and the value stand beside it.
final class PixelSteps: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private let label: String, values: [Double], names: [String]
    var value: Double { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?
    private static let sweep: [CGFloat] = [-120, -40, 40, 120]   // degrees from 12 o'clock, clockwise
    init(label: String, values: [Double], names: [String]) {
        self.label = label; self.values = values; self.names = names; self.value = values[values.count / 2]
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.slider); setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var index: Int { values.enumerated().min { abs($0.element - value) < abs($1.element - value) }?.offset ?? 0 }
    private var trackX0: CGFloat { 14 }
    private var trackX1: CGFloat { bounds.width - 14 }
    private func stopX(_ i: Int) -> CGFloat { trackX0 + (trackX1 - trackX0) * CGFloat(i) / CGFloat(max(values.count - 1, 1)) }
    private func angle(_ i: Int) -> CGFloat { Self.sweep[min(i, Self.sweep.count - 1)] * .pi / 180 }
    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        let sel = index, cy: CGFloat = 12
        ink.setFill(); NSRect(x: trackX0 - 2, y: cy - 3, width: trackX1 - trackX0 + 4, height: 6).fill()   // the rail
        ToggleControl.ballRed.setFill(); NSRect(x: trackX0, y: cy - 1, width: stopX(sel) - trackX0, height: 2).fill()
        cream.withAlphaComponent(0.6).setFill(); NSRect(x: stopX(sel), y: cy - 1, width: trackX1 - stopX(sel), height: 2).fill()
        let tiny = NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy)
        for i in values.indices {   // a tick and the speed under every stop
            ink.setFill(); NSRect(x: stopX(i) - 1, y: cy - 6, width: 2, height: 12).fill()
            let t = NSAttributedString(string: names[i], attributes: [.font: tiny, .foregroundColor: i == sel ? cream : cream.withAlphaComponent(0.6)])
            t.draw(at: NSPoint(x: stopX(i) - t.size().width / 2, y: 22))
        }
        let k = NSRect(x: stopX(sel) - 9, y: cy - 9, width: 18, height: 18)   // the knob is a little clock
        ink.setFill(); PixelShape.block(k.insetBy(dx: -2, dy: -2), notch: 4).fill()
        cream.setFill(); PixelShape.block(k, notch: 3).fill()
        let hand = NSBezierPath(); hand.move(to: NSPoint(x: k.midX, y: k.midY))
        let a = angle(sel); hand.line(to: NSPoint(x: k.midX + sin(a) * 6, y: k.midY - cos(a) * 6))
        hand.lineWidth = 2; hand.lineCapStyle = .round; ToggleControl.ballRed.setStroke(); hand.stroke()
        ink.setFill(); NSRect(x: k.midX - 1, y: k.midY - 1, width: 2, height: 2).fill()
    }
    private func set(from e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let i = values.indices.min { abs(stopX($0) - p.x) < abs(stopX($1) - p.x) } ?? 0
        if values[i] != value {
            value = values[i]; onChange?(value)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)   // a click at every tick
        }
    }
    override func mouseDown(with event: NSEvent) { set(from: event) }
    override func mouseDragged(with event: NSEvent) { set(from: event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The two-way switch under the stage: the character (a black silhouette) or the speech bubble (a black bubble), in the pixel style.
final class PixelTab: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private let kind: Int   // 0 buddy, 1 bubble, 2 reactions (the Events pane)
    var isOn = false { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private static let eventGrid = ["......kkk..", ".....kkk...", "....kkk....", "...kkkkkk..", "..kkkkkk...", ".....kkk...", "....kk.....", "...kk......", "..k........"]
    private static let creatureGrid = ["..k.....k..", ".kkk...kkk.", ".kkkkkkkkk.", "kkkkkkkkkkk", "kkkkkkkkkkk", "kkkkkkkkkkk", ".kkkkkkkkk.", "..kkkkkkk..", "..kk...kk.."]
    private static let bubbleGrid = ["..kkkkkkk..", ".kkkkkkkkk.", "kkkkkkkkkkk", "kkkkkkkkkkk", "kkkkkkkkkkk", ".kkkkkkkkk.", "..kkkkkkk..", "...kkk.....", "...k......."]
    init(kind: Int) {
        self.kind = kind
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.radioButton); setAccessibilityLabel(["Buddy", "Bubble", "Reactions"][kind])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        ink.setFill(); PixelShape.block(bounds, notch: 3).fill()
        let face = bounds.insetBy(dx: 2, dy: 2)
        (isOn ? ToggleControl.ballRed : NSColor(srgbRed: 0.93, green: 0.88, blue: 0.80, alpha: hover ? 1 : 0.9)).setFill()
        PixelShape.block(face, notch: 2).fill()
        let grid = kind == 0 ? Self.creatureGrid : (kind == 1 ? Self.bubbleGrid : Self.eventGrid), px: CGFloat = 2
        let ox = (bounds.width - 11 * px) / 2, oy: CGFloat = 5
        let fg = isOn ? NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1) : ink   // black on cream; cream on the red when chosen
        fg.setFill()
        for (y, row) in grid.enumerated() { for (x, c) in row.enumerated() where c == "k" { NSRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y) * px, width: px, height: px).fill() } }
        let label = NSAttributedString(string: ["BUDDY", "BUBBLE", "REACT"][kind], attributes: [.font: NSFont.monospacedSystemFont(ofSize: 7, weight: .heavy), .foregroundColor: fg])
        label.draw(at: NSPoint(x: bounds.midX - label.size().width / 2, y: bounds.height - 13))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
}

/// The Pokémon's name on a dark pixel plate, between the two arrows.
final class PixelPlate: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// The plate's text: the buddy's name, or on the Bubble tab the animation whose bubble is being edited.
    var stringValue = "" { didSet { needsDisplay = true; if stringValue != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private static let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy)
    private static let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1), .kern: 1]
    private static func width(_ t: String) -> CGFloat { ceil((t as NSString).size(withAttributes: [.font: font, .kern: 1]).width) }
    /// The plate's width for its text (the text decides how long it is; the caller caps it).
    var idealWidth: CGFloat { Self.width(stringValue.uppercased()) + 22 }
    /// The text cut with a tail ellipsis to fit `avail` points.
    func shownText(in avail: CGFloat) -> String {
        var t = stringValue.uppercased()
        if Self.width(t) <= avail { return t }
        while !t.isEmpty, Self.width(t + "…") > avail { t.removeLast() }
        return t.isEmpty ? "" : t + "…"
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        ink.setFill(); PixelShape.block(bounds, notch: 3).fill()
        NSColor(srgbRed: 0.27, green: 0.19, blue: 0.23, alpha: 1).setFill(); PixelShape.block(bounds.insetBy(dx: 2, dy: 2), notch: 2).fill()
        let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineBreakMode = .byClipping
        var at = Self.attrs; at[.paragraphStyle] = para
        let t = NSAttributedString(string: shownText(in: bounds.width - 16), attributes: at)
        let h = t.size().height
        t.draw(in: NSRect(x: 8, y: (bounds.height - h) / 2, width: bounds.width - 16, height: h))
    }
}

/// A red pixel button with cream lettering (the Save button).
final class PixelButton: TipView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    var title: String { didSet { needsDisplay = true } }
    var icon: [String]? { didSet { needsDisplay = true } }   // a pixel picture drawn instead of the title
    var symbol: String? { didSet { needsDisplay = true } }   // or a system symbol, tinted like the pixels
    var onTap: (() -> Void)?
    var isOn = false { didSet { needsDisplay = true } }   // a switch-like button that stays lit (teal) while on
    var badge = 0 { didSet { needsDisplay = true } }      // a small number on the corner (how many animations are selected)
    var dot = false { didSet { needsDisplay = true } }    // a small orange dot: something is unsaved
    /// A switch rather than a lit button: the face is `on` while `isOn` and `off` otherwise (the Bubble tab's All animations: red / grey). nil = the usual red, teal when on.
    var switchTint: (on: NSColor, off: NSColor)? { didSet { needsDisplay = true } }
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    static let floppy = ["kkkkkkkkk.", "kosssskokk", "kosssskook", "kooooooook", "kowwwwwwok", "kowwwwwwok", "kowwwwwwok", "kowwwwwwok", "kooooooook", "kkkkkkkkkk"]
    static let tick = ["..........", ".........o", "........oo", "o......oo.", "oo....oo..", ".oo..oo...", "..oooo....", "...oo.....", "..........", ".........."]
    var dim = false { didSet { needsDisplay = true; if icon == nil { alphaValue = dim ? 0.45 : 1 } } }   // nothing to do: faint
    private let spinner = CAShapeLayer()
    /// A progress circle (a turning arc) in place of the picture.
    var busy = false {
        didSet {
            guard busy != oldValue else { return }
            wantsLayer = true
            if busy {
                let d: CGFloat = 14
                spinner.frame = CGRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
                spinner.path = CGPath(ellipseIn: spinner.bounds.insetBy(dx: 1, dy: 1), transform: nil)
                spinner.fillColor = nil; spinner.strokeColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
                spinner.lineWidth = 2.5; spinner.lineCap = .butt; spinner.strokeEnd = 0.72
                let turn = CABasicAnimation(keyPath: "transform.rotation.z"); turn.fromValue = 0; turn.toValue = -2 * Double.pi; turn.duration = 0.7; turn.repeatCount = .infinity
                spinner.add(turn, forKey: "turn")
                layer?.addSublayer(spinner)
            } else { spinner.removeAllAnimations(); spinner.removeFromSuperlayer() }
            needsDisplay = true
        }
    }
    private static let iconPalette: [Character: NSColor] = ["k": NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), "o": NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1),
                                                           "s": NSColor(srgbRed: 0.55, green: 0.58, blue: 0.68, alpha: 1), "w": .white]
    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title.prefix(1) + title.dropFirst().lowercased())
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        drawBody()
        if dot { NSColor.systemOrange.setFill(); NSBezierPath(ovalIn: NSRect(x: bounds.maxX - 10, y: 1, width: 9, height: 9)).fill(); NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1).setStroke(); let o = NSBezierPath(ovalIn: NSRect(x: bounds.maxX - 10, y: 1, width: 9, height: 9)); o.lineWidth = 1.5; o.stroke() }
    }
    private func drawBody() {
        NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1).setFill(); PixelShape.block(bounds, notch: 3).fill()
        let face = bounds.insetBy(dx: 2, dy: 2)
        if let t = switchTint {
            let base = isOn ? t.on : t.off
            (pressed ? (base.blended(withFraction: 0.25, of: .black) ?? base) : (hover ? (base.blended(withFraction: 0.15, of: .white) ?? base) : base)).setFill()
        } else {
            (pressed ? NSColor(srgbRed: 0.75, green: 0.12, blue: 0.14, alpha: 1) : (isOn ? NSColor(srgbRed: 0.10, green: 0.55, blue: 0.58, alpha: 1) : (hover ? NSColor(srgbRed: 1, green: 0.28, blue: 0.28, alpha: 1) : ToggleControl.ballRed))).setFill()
        }
        PixelShape.block(face, notch: 2).fill()
        NSColor.white.withAlphaComponent(0.35).setFill(); NSRect(x: face.minX + 3, y: face.minY + 2, width: face.width - 6, height: 2).fill()
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .heavy).applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)]))) {
            let r = NSRect(x: (bounds.width - img.size.width) / 2, y: (bounds.height - img.size.height) / 2 + (pressed ? 1 : 0), width: img.size.width, height: img.size.height)
            img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if badge > 0 {
                let t = NSAttributedString(string: "\(badge)", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy), .foregroundColor: NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)])
                let d = max(t.size().width + 6, 12), c = NSRect(x: bounds.maxX - d - 1, y: 1, width: d, height: 12)
                NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).setFill(); NSBezierPath(roundedRect: c, xRadius: 6, yRadius: 6).fill()
                t.draw(at: NSPoint(x: c.midX - t.size().width / 2, y: c.midY - t.size().height / 2))
            }
            return
        }
        if busy { return }   // the turning arc is a layer
        if let icon {   // pixel by pixel, 2 points each, in the middle of the button
            let px: CGFloat = 2, w = CGFloat(icon[0].count) * px, h = CGFloat(icon.count) * px
            let ox = (bounds.width - w) / 2, oy = (bounds.height - h) / 2 + (pressed ? 1 : 0)
            for (y, row) in icon.enumerated() { for (x, ch) in row.enumerated() { guard let c = Self.iconPalette[ch] else { continue }
                (dim ? c.withAlphaComponent(0.45) : c).setFill(); NSRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y) * px, width: px, height: px).fill() } }
            return
        }
        let t = NSAttributedString(string: title, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .heavy), .foregroundColor: NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1), .kern: 1])
        t.draw(at: NSPoint(x: bounds.midX - t.size().width / 2, y: bounds.midY - t.size().height / 2 + (pressed ? 1 : 0)))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) { let inside = bounds.contains(convert(event.locationInWindow, from: nil)); pressed = false; if inside { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
}


/// The stack of reaction types in "Edit priority": drag a row up or down; the top one wins the bubble slot when several are going on at once.
final class PriorityStack: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    struct Row { var key: String; var title: String; var caption: String; var images: [CGImage]; var symbol: String? }
    var rows: [String: Row] = [:]
    var order: [String] = [] { didSet { needsDisplay = true } }
    var onReorder: (([String]) -> Void)?
    static let rowH: CGFloat = 62, gap: CGFloat = 10
    private var dragIndex: Int?, grab: CGFloat = 0, dragY: CGFloat = 0

    private var preview: [String] {
        guard let d = dragIndex, order.indices.contains(d) else { return order }
        var o = order; let k = o.remove(at: d); o.insert(k, at: target); return o
    }
    private var target: Int {
        let step = Self.rowH + Self.gap
        return min(max(Int(((dragY + Self.rowH / 2) / step).rounded(.down)), 0), max(order.count - 1, 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        let step = Self.rowH + Self.gap
        let shown = preview
        for (i, key) in shown.enumerated() where key != (dragIndex.map { order[$0] } ?? "") {
            drawRow(key, rank: i, y: CGFloat(i) * step, lifted: false, ink: ink, cream: cream)
        }
        if let d = dragIndex, order.indices.contains(d) {
            drawRow(order[d], rank: target, y: min(max(dragY, 0), CGFloat(order.count - 1) * step), lifted: true, ink: ink, cream: cream)
        }
    }

    private func drawRow(_ key: String, rank: Int, y: CGFloat, lifted: Bool, ink: NSColor, cream: NSColor) {
        guard let r = rows[key] else { return }
        let box = NSRect(x: 0, y: y, width: bounds.width, height: Self.rowH)
        ink.setFill(); PixelShape.block(box.insetBy(dx: lifted ? -3 : 0, dy: lifted ? -3 : 0), notch: 4).fill()
        (lifted ? NSColor.white : cream).setFill(); PixelShape.block(box.insetBy(dx: 3, dy: 3), notch: 3).fill()
        let badge = NSRect(x: box.minX + 12, y: box.midY - 16, width: 32, height: 32)
        ToggleControl.ballRed.setFill(); PixelShape.block(badge, notch: 3).fill()
        let n = NSAttributedString(string: "\(rank + 1)", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 16, weight: .heavy), .foregroundColor: cream])
        n.draw(at: NSPoint(x: badge.midX - n.size().width / 2, y: badge.midY - n.size().height / 2))
        let icon = NSRect(x: badge.maxX + 14, y: box.midY - 24, width: 48, height: 48)
        if let sym = r.symbol, let img = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 26, weight: .heavy).applying(NSImage.SymbolConfiguration(paletteColors: [ink]))) {
            img.draw(in: NSRect(x: icon.midX - img.size.width / 2, y: icon.midY - img.size.height / 2, width: img.size.width, height: img.size.height))
        } else {
            for im in r.images {
                NSImage(cgImage: im, size: NSSize(width: im.width, height: im.height))
                    .draw(in: icon, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            }
        }
        let t = NSAttributedString(string: r.title.uppercased(), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .heavy), .foregroundColor: ink, .kern: 1])
        t.draw(at: NSPoint(x: icon.maxX + 16, y: box.midY - 18))
        let cap = rank == 0 ? "HIGHEST · " + r.caption : (rank == order.count - 1 ? "LOWEST · " + r.caption : r.caption)
        NSAttributedString(string: cap, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold), .foregroundColor: ink.withAlphaComponent(0.6)])
            .draw(at: NSPoint(x: icon.maxX + 16, y: box.midY + 2))
        for k in 0..<3 {   // grip
            ink.withAlphaComponent(0.45).setFill(); NSRect(x: box.maxX - 34, y: box.midY - 9 + CGFloat(k) * 7, width: 20, height: 3).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = Int(p.y / (Self.rowH + Self.gap))
        guard order.indices.contains(i), p.y - CGFloat(i) * (Self.rowH + Self.gap) <= Self.rowH else { return }
        dragIndex = i; grab = p.y - CGFloat(i) * (Self.rowH + Self.gap); dragY = CGFloat(i) * (Self.rowH + Self.gap)
        NSCursor.closedHand.set(); needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard dragIndex != nil else { return }
        dragY = convert(event.locationInWindow, from: nil).y - grab; needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard dragIndex != nil else { return }
        let o = preview
        dragIndex = nil; NSCursor.arrow.set()
        if o != order { order = o; onReorder?(o) } else { needsDisplay = true }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}


/// A small popup next to a control saying briefly what it does; any click closes it.
enum Tip {
    private static var current: NSPopover?
    private static var closer: DispatchWorkItem?
    static var isShown: Bool { current?.isShown == true }
    static var lastText = ""   // what the bubble said last (for the self-test)
    static func hide() { closer?.cancel(); current?.close(); current = nil }
    /// One line of help (11 pt) beside a control, closed by any click, Esc, or by itself after a few seconds (one one-shot timer, no polling).
    /// `lines` > 1 wraps a longer explanation (the `i` buttons).
    static func show(_ text: String, from view: NSView, lines: Int = 1) {
        hide(); lastText = text
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let maxW: CGFloat = lines == 1 ? 380 : 240
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font; label.textColor = ink.withAlphaComponent(0.9)
        label.maximumNumberOfLines = lines; label.lineBreakMode = .byTruncatingTail
        label.preferredMaxLayoutWidth = maxW
        let size = lines == 1 ? NSSize(width: min(ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2, maxW), height: 15) : label.sizeThatFits(NSSize(width: maxW, height: 400))
        label.frame = NSRect(x: 10, y: 7, width: size.width, height: size.height)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 20, height: size.height + 14))
        host.addSubview(label)
        let vc = NSViewController(); vc.view = host
        let pop = NSPopover()
        pop.contentViewController = vc; pop.behavior = .transient; pop.animates = false
        pop.appearance = Theme.light
        // On the side with room: controls in the upper half of the window get the bubble below them, the ones along the bottom get it above.
        var below = true
        if let win = view.window, let h = win.contentView?.bounds.height { below = view.convert(view.bounds, to: nil).midY >= h * 0.4 }   // window coordinates grow upwards
        let edge: NSRectEdge = below ? (view.isFlipped ? .maxY : .minY) : (view.isFlipped ? .minY : .maxY)
        pop.show(relativeTo: view.bounds, of: view, preferredEdge: edge)
        current = pop
        let w = DispatchWorkItem { if current === pop { hide() } }
        closer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (lines == 1 ? 4 : 9), execute: w)
    }
}

/// A studio control that explains itself on a right-click (or Ctrl-click): `StageView` listens for those and shows the bubble. Nothing shows on hover.
class TipView: NSView {
    var tip: String?
    /// What to say for the point under the pointer (a view with small parts, like a tile's corner marks, can say something for each).
    func tipText(at p: NSPoint) -> String? { tip }
}


/// First pictures of animation files for the studio's strips, kept while the window is open and keyed by the file's modification time and size,
/// so a changed file is always read again and switching between Pokémon does not decode everything twice.
enum ThumbCache {
    private static var images: [String: CGImage] = [:]
    private static var order: [String] = []
    static func first(of original: String, height: Int = 48) -> CGImage? {
        let path = Shiny.resolve(original)   // normal and shiny never share an entry
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        let k = "\(path)|\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\((a?[.size] as? NSNumber)?.intValue ?? 0)|\(height)"
        if let hit = images[k] { return hit }
        guard let img = loadSprite(path: path, scale: 2, height: CGFloat(height))?.frames.first else { return nil }
        images[k] = img; order.append(k)
        if order.count > 240 { images[order.removeFirst()] = nil }
        return img
    }
    static func drop() { images = [:]; order = [] }
}


/// The turntable handle for VoiceOver: an adjustable value ("Facing front left") with increment / decrement.
final class DialAXElement: NSAccessibilityElement {
    var valueText: () -> String = { "" }
    var step: ((Int) -> Void)?
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { "Turntable handle" }
    override func accessibilityValue() -> Any? { valueText() }
    override func accessibilityPerformIncrement() -> Bool { step?(1); return true }
    override func accessibilityPerformDecrement() -> Bool { step?(-1); return true }
}
