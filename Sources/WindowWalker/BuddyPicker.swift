import AppKit

/// The buddy picker that opens beside the panel (PokeBar's "Choose Pokémon" column): franchise chips, a search field and one card
/// per buddy with a big preview. Browsing the Pokémon turns it into a Pokédex: entries are numbered, show their types and species,
/// and the buddy in use gets an entry card on top. Built when the panel opens, freed when it closes; previews load as rows draw.
final class BuddyPickerView: PanelCard, NSTextFieldDelegate {
    struct Entry { let url: URL; let name: String; let franchise: String; let dex: PokedexEntry? }

    private unowned let app: AppDelegate
    private var entries: [Entry] = []
    private var franchises: [String] = []
    private var filter = "All"
    private var query = ""
    private let title = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "Tap the star on a buddy to pin it here")
    private var hintWork: DispatchWorkItem?
    /// A pin changed (the panel refreshes Quick Swap and the header star).
    var onPinChanged: (() -> Void)?
    private let chipBox = FlippedView()
    private let searchCard = PanelCard()
    private let search = NSTextField()
    private let scroll = NSScrollView()
    private let list = FlippedView()
    private var detail: DexCardView?
    private(set) var rows: [String: BuddyRowView] = [:]
    private(set) var items: [Entry] = []   // what the list shows; only the rows on screen exist as views
    private let pitch = BuddyRowView.height + 8

    /// Frames follow the panel: set the height and call layout.
    init(app: AppDelegate, width: CGFloat) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        let groups = app.spriteGroups()
        for g in groups { for f in g.files {
            let n = spriteDisplayName(f.path)
            entries.append(Entry(url: f, name: n, franchise: g.name, dex: isPokemon(g.name) ? Pokedex.entry(forSpriteNamed: n) : nil))
        } }
        franchises = groups.map(\.name)
        let current = app.spritePath.flatMap { p in entries.first { $0.url.path == p }?.franchise }
        filter = app.panelFilter ?? current ?? "All"
        if filter != "All", !franchises.contains(filter) { filter = "All" }

        title.isHidden = true   // the page's Back bar names it
        hint.font = .systemFont(ofSize: 12, weight: .medium); hint.textColor = Theme.plum; hint.isHidden = true
        addSubview(title); addSubview(hint)
        addSubview(chipBox)

        searchCard.fill = Theme.buttonFill
        searchCard.stroke = Theme.headerStroke
        addSubview(searchCard)
        let glass = NSImageView()
        glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [Theme.inkSoft])))
        glass.frame = NSRect(x: 10, y: 8, width: 16, height: 16)
        searchCard.addSubview(glass)
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 12, weight: .medium)
        search.placeholderString = "Search buddies"
        search.delegate = self
        search.frame = NSRect(x: 30, y: 7, width: width - 20 - 40, height: 18)
        search.autoresizingMask = [.width]
        searchCard.addSubview(search)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.wantsLayer = true   // composited: no stale pixels when rows come and go
        scroll.documentView = list
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func isPokemon(_ franchise: String) -> Bool { franchise.lowercased().hasPrefix("pok") && Pokedex.isAvailable }
    private var dexMode: Bool { filter != "All" && isPokemon(filter) }

    // MARK: Content

    private var shown: [Entry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var out = entries.filter { filter == "All" || $0.franchise == filter }
        if !q.isEmpty {
            out = out.filter { e in
                e.name.lowercased().contains(q) || e.franchise.lowercased().contains(q) || (e.dex.map { $0.number.contains(q) || $0.types.contains { $0.contains(q) } } ?? false)
            }
        }
        if dexMode { out.sort { ($0.dex?.id ?? Int.max, $0.name) < ($1.dex?.id ?? Int.max, $1.name) } }
        return out
    }

    /// Rebuilds the chips, the dex card and the list (for a new filter, search text or pick).
    func rebuild() {
        title.stringValue = dexMode ? "Pokédex" : "Choose Buddy"
        chipBox.subviews.forEach { $0.removeFromSuperview() }
        for name in ["All"] + franchises {
            chipBox.addSubview(ChipButton(title: name, on: name == filter) { [weak self] in
                guard let self else { return }
                self.filter = name
                self.app.panelFilter = name
                self.rebuild()
            })
        }
        detail?.removeFromSuperview(); detail = nil
        if dexMode, let path = app.spritePath, let e = entries.first(where: { $0.url.path == path }), let d = e.dex {
            let card = DexCardView(entry: d, preview: previewImage(for: e.url), width: bounds.width - 20)
            card.shinySeen = app.shinySeen(e.url.path); card.canShiny = app.hasShinyArt(e.url.path); card.shinyOn = app.isShiny(e.url.path)
            card.onShiny = { [weak self] in self?.app.setShiny(!(self?.app.isShiny(e.url.path) ?? false), for: e.url.path) }
            addSubview(card)
            detail = card
        }
        rows = [:]
        list.subviews.forEach { $0.removeFromSuperview() }
        list.needsDisplay = true; scroll.contentView.needsDisplay = true   // nothing of the old rows may stay painted
        let w = bounds.width - 20
        list.frame = NSRect(x: 0, y: 0, width: w, height: 0)   // its width first: rows autoresize with it
        items = shown
        var y = CGFloat(items.count) * pitch
        if items.isEmpty {
            let none = NSTextField(labelWithString: query.isEmpty ? "No buddies here yet." : "No buddies found.")
            none.font = .systemFont(ofSize: 12, weight: .medium)
            none.textColor = Theme.inkSoft
            none.alignment = .center
            none.frame = NSRect(x: 0, y: 14, width: w, height: 18)
            list.addSubview(none)
            y = 50
        }
        // Adding your own: dashed rows at the end of the list, like PokeBar's empty party slots.
        for (label, symbol, action) in [("Add your own GIF…", "plus", { [weak self] in self?.app.addFromPicker() }),
                                        ("Import a sprite sheet…", "square.grid.3x3", { [weak self] in self?.app.importFromPicker() })] as [(String, String, () -> Void)] {
            let add = AddRowView(title: label, symbol: symbol, width: w, action: action)
            add.frame.origin = NSPoint(x: 0, y: y + 2)
            list.addSubview(add)
            y += AddRowView.height + 6
        }
        list.frame = NSRect(x: 0, y: 0, width: w, height: y + 4)
        scroll.contentView.scroll(to: .zero)
        showVisibleRows()
        needsLayout = true
    }

    @objc private func scrolled() { showVisibleRows() }

    /// Creates the rows in view (plus a screenful of margin) and drops the ones that scrolled far away, so opening the picker costs
    /// a handful of views however many buddies there are.
    private func showVisibleRows() {
        guard !items.isEmpty else { return }
        let vis = scroll.contentView.bounds
        let first = max(0, Int((vis.minY - 200) / pitch)), last = min(items.count - 1, Int((vis.maxY + 200) / pitch))
        guard first <= last else { return }
        let w = list.bounds.width
        for (path, row) in rows where row.frame.maxY < vis.minY - 400 || row.frame.minY > vis.maxY + 400 { list.setNeedsDisplay(row.frame); row.removeFromSuperview(); rows[path] = nil }
        for i in first...last {
            let e = items[i]
            if rows[e.url.path] != nil { continue }
            let row = BuddyRowView(entry: e, width: w, checked: e.url.path == app.spritePath, pinned: app.quickSwaps.contains(e.url.path)) { [weak self] in self?.app.useSprite(e.url.path) }
            row.onPin = { [weak self, weak row] in self?.togglePin(e.url.path, row) }
            row.frame.origin = NSPoint(x: 0, y: CGFloat(i) * pitch)
            list.addSubview(row)
            rows[e.url.path] = row
        }
    }

    /// "Tap the star on a buddy to pin it here": shown when the page was opened from an empty Quick Swap cell.
    func showPinHint(_ on: Bool, text: String? = nil) {
        hintWork?.cancel()
        if let text { hint.stringValue = text } else { hint.stringValue = "Tap the star on a buddy to pin it here" }
        hint.isHidden = !on
        needsLayout = true
        if on, text != nil {   // a short message (Quick Swap is full): it goes away by itself
            let w = DispatchWorkItem { [weak self] in self?.hint.isHidden = true; self?.needsLayout = true }
            hintWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
        }
    }

    /// Puts the cursor in the search field (typing searches at once).
    func focusSearch() { window?.makeFirstResponder(search) }

    private func togglePin(_ path: String, _ row: BuddyRowView?) {
        switch app.togglePin(path) {
        case .pinned: row?.pinned = true
        case .unpinned: row?.pinned = false
        case .full: showPinHint(true, text: "Quick Swap is full (6). Unpin one first")
        }
        onPinChanged?()
    }

    func setChecked(_ path: String?) {
        for (p, r) in rows { r.checked = p == path }
        if dexMode { rebuildDetailOnly() }
    }

    private func rebuildDetailOnly() {
        detail?.removeFromSuperview(); detail = nil
        if let path = app.spritePath, let e = entries.first(where: { $0.url.path == path }), let d = e.dex {
            let card = DexCardView(entry: d, preview: previewImage(for: e.url), width: bounds.width - 20)
            card.shinySeen = app.shinySeen(e.url.path); card.canShiny = app.hasShinyArt(e.url.path); card.shinyOn = app.isShiny(e.url.path)
            card.onShiny = { [weak self] in self?.app.setShiny(!(self?.app.isShiny(e.url.path) ?? false), for: e.url.path) }
            addSubview(card)
            detail = card
        }
        needsLayout = true
    }

    /// Sets the search text (the self-test, and a way to clear it).
    func search(_ text: String) { search.stringValue = text; query = text; rebuild() }

    func controlTextDidChange(_ obj: Notification) {
        query = search.stringValue
        rebuild()
    }

    #if SELFTEST
    /// For the self-test: the mode, the number of rows, whether the entry card shows, and the first three dex numbers.
    var testInfo: String {
        let nums = shown.prefix(3).map { $0.dex?.number ?? "-" }.joined(separator: ",")
        return "mode=\(dexMode ? "pokedex" : "plain") filter=\(filter) cards=\(detail != nil ? 1 : 0) first=\(nums) chips=\(chipBox.subviews.count)"
    }
    #endif

    // MARK: Layout

    deinit { NotificationCenter.default.removeObserver(self) }

    override func layout() {
        super.layout()
        let w = bounds.width - 20
        var y: CGFloat = 12
        hint.frame = NSRect(x: 12, y: y, width: w, height: 16)
        if !hint.isHidden { y += 22 }
        // Chips wrap onto as many lines as they need.
        var x: CGFloat = 0, rowY: CGFloat = 0
        for chip in chipBox.subviews {
            if x + chip.frame.width > w, x > 0 { x = 0; rowY += chip.frame.height + 6 }
            chip.frame.origin = NSPoint(x: x, y: rowY)
            x += chip.frame.width + 6
        }
        let chipsH = (chipBox.subviews.last.map { rowY + $0.frame.height } ?? 0)
        chipBox.frame = NSRect(x: 10, y: y, width: w, height: chipsH)
        y += chipsH + 10
        searchCard.frame = NSRect(x: 10, y: y, width: w, height: 32)
        y += 32 + 10
        if let detail {
            detail.frame.origin = NSPoint(x: 10, y: y)
            y += detail.frame.height + 10
        }
        scroll.frame = NSRect(x: 10, y: y, width: w, height: max(0, bounds.height - y - 10))
        showVisibleRows()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One buddy: a 54 pt preview tile, the name, a second line, and a ring around the one in use. In the Pokédex it carries the number
/// and the type pills.
final class BuddyRowView: NSView {
    static let height: CGFloat = 66
    override var isFlipped: Bool { true }
    private let entry: BuddyPickerView.Entry
    private var picture: NSImage?
    private var loading = false
    private static let memory: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 120; return c }()
    static func dropMemory() { memory.removeAllObjects() }
    private static let queue = DispatchQueue(label: "windowwalker.previews", qos: .userInitiated)

    /// The preview (never the whole pack): from memory, else from its small cached PNG, else cut from the GIF's one frame, all off the
    /// main thread so scrolling a thousand buddies never waits on the disk. The row draws a blank tile until it arrives.
    private func loadPicture() {
        let key = entry.url.path as NSString
        if let hit = Self.memory.object(forKey: key) { picture = hit; return }
        if let p = portraitImage(for: entry.url) {   // a portrait is tiny: no need to wait for it
            let img = NSImage(cgImage: p, size: NSSize(width: p.width, height: p.height))
            Self.memory.setObject(img, forKey: key); picture = img; return
        }
        guard !loading else { return }
        loading = true
        let url = entry.url
        Self.queue.async { [weak self] in
            let img = previewImage(for: url).map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            DispatchQueue.main.async {
                if let img { Self.memory.setObject(img, forKey: key) }
                guard let self else { return }
                self.loading = false
                self.picture = img
                self.needsDisplay = true
            }
        }
    }
    private let pills: [NSImage]
    private let onPick: () -> Void
    var checked: Bool { didSet { if checked != oldValue { needsDisplay = true; setAccessibilityValue(checked ? "selected" : nil) } } }
    var pinned: Bool { didSet { if pinned != oldValue { needsDisplay = true } } }
    var onPin: (() -> Void)?
    private var starRect: NSRect { NSRect(x: bounds.width - 32, y: (bounds.height - 22) / 2, width: 22, height: 22) }
    private var hover = false { didSet { needsDisplay = true } }

    init(entry: BuddyPickerView.Entry, width: CGFloat, checked: Bool, pinned: Bool = false, onPick: @escaping () -> Void) {
        self.entry = entry; self.checked = checked; self.pinned = pinned; self.onPick = onPick
        pills = (entry.dex?.types ?? []).map { typePill($0) }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(entry.name)
        setAccessibilityValue(checked ? "selected" : nil)
        toolTip = entry.name
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
        if checked { ToggleControl.ballRed.withAlphaComponent(0.14).setFill(); card.fill() }
        else if hover { NSColor.white.withAlphaComponent(0.35).setFill(); card.fill() }
        (checked ? ToggleControl.ballRed.withAlphaComponent(0.85) : NSColor.black.withAlphaComponent(0.09)).setStroke()
        card.lineWidth = checked ? 1.8 : 1
        card.stroke()

        let tile = NSRect(x: 8, y: (bounds.height - 52) / 2, width: 52, height: 52)
        NSColor.black.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8).fill()
        if picture == nil { loadPicture() }
        if let p = picture, p.size.width > 0, p.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8).addClip()   // square portraits take the tile's corners
            let inner = tile.insetBy(dx: 0, dy: 0)
            let s = min(inner.width / p.size.width, inner.height / p.size.height)
            let size = NSSize(width: p.size.width * s, height: p.size.height * s)
            p.draw(in: NSRect(x: inner.midX - size.width / 2, y: inner.maxY - size.height, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        }

        let x: CGFloat = 74
        let right = bounds.width - 40 - (checked ? 20 : 0)
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: Theme.ink]
        let subAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .regular), .foregroundColor: Theme.inkSoft]
        let secondary: String
        if let d = entry.dex { secondary = "No. \(d.number)" + (d.genus.isEmpty ? "" : " · \(d.genus)") } else { secondary = entry.franchise }
        let top: CGFloat = pills.isEmpty ? 16 : 9
        (entry.name as NSString).draw(with: NSRect(x: x, y: top, width: right - x, height: 20), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: nameAttrs)
        (secondary as NSString).draw(with: NSRect(x: x, y: top + 20, width: right - x, height: 15), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: subAttrs)
        var px = x
        for pill in pills {
            pill.draw(in: NSRect(x: px, y: bounds.height - 20, width: pill.size.width, height: pill.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            px += pill.size.width + 4
        }
        if (NSApp.delegate as? AppDelegate)?.isShiny(entry.url.path) == true {   // a tiny sparkle on buddies that show their shiny colours
            if let s = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Shiny")?.withSymbolConfiguration(.init(pointSize: 10, weight: .heavy).applying(.init(paletteColors: [NSColor(srgbRed: 0.95, green: 0.7, blue: 0.05, alpha: 1)]))) {
                s.draw(in: NSRect(x: tile.maxX - 12, y: tile.minY + 1, width: 11, height: 11), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        if checked, let ball = Optional(pokeballIcon(side: 14)) {
            ball.draw(in: NSRect(x: bounds.width - 54, y: (bounds.height - 14) / 2, width: 14, height: 14), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if hover || pinned, let s = NSImage(systemSymbolName: pinned ? "star.fill" : "star", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [pinned ? ToggleControl.ballRed : Theme.inkSoft]))) {
            let r = starRect
            s.draw(in: NSRect(x: r.midX - s.size.width / 2, y: r.midY - s.size.height / 2, width: s.size.width, height: s.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        if starRect.insetBy(dx: -4, dy: -6).contains(p), hover || pinned { onPin?() } else { onPick() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onPick(); return true }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: pinned ? "Unpin from Quick Swap" : "Pin to Quick Swap") { [weak self] in self?.onPin?(); return true }]
    }
}

/// "Add your own GIF…": a dashed card at the end of the list.
final class AddRowView: NSView {
    static let height: CGFloat = 40
    override var isFlipped: Bool { true }
    private let title: String, symbol: String
    private let action: () -> Void
    private var hover = false { didSet { needsDisplay = true } }

    init(title: String, symbol: String, width: CGFloat, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.action = action
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        if hover { NSColor.white.withAlphaComponent(0.3).setFill(); path.fill() }
        Theme.plum.withAlphaComponent(0.3).setStroke()
        path.lineWidth = 1
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.stroke()
        let ink = Theme.plum.withAlphaComponent(0.8)
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .bold).applying(.init(paletteColors: [ink])))
        let text = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: ink])
        let total = (icon?.size.width ?? 0) + 8 + text.size().width
        var x = (bounds.width - total) / 2
        if let icon { icon.draw(in: NSRect(x: x, y: (bounds.height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil); x += icon.size.width + 8 }
        text.draw(at: NSPoint(x: x, y: (bounds.height - text.size().height) / 2))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { action() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { action(); return true }
}

/// The Pokédex entry of the buddy in use: a red header strip, a big picture on a "screen", number, name, species, types, generation.
final class DexCardView: NSView {
    override var isFlipped: Bool { true }
    private let entry: PokedexEntry
    private let picture: NSImage?
    private let pills: [NSImage]
    var shinySeen = false                 // a lucky shiny was found: a star on the card
    var canShiny = false, shinyOn = false // this buddy has shiny art; whether it shows it
    var onShiny: (() -> Void)?
    private var shinyChip: NSRect { NSRect(x: bounds.width - 12 - 46 - 62, y: 3, width: 56, height: 16) }

    override func mouseUp(with event: NSEvent) {
        if canShiny, shinyChip.contains(convert(event.locationInWindow, from: nil)) { onShiny?() }
    }

    init(entry: PokedexEntry, preview: CGImage?, width: CGFloat) {
        self.entry = entry
        picture = preview.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        pills = entry.types.map { typePill($0, height: 18) }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 112))
        setAccessibilityElement(true)
        setAccessibilityLabel("Pokédex entry \(entry.number), \(entry.name)")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.white.withAlphaComponent(0.5).setFill()
        card.fill()
        NSGraphicsContext.saveGraphicsState()
        card.addClip()
        ToggleControl.ballRed.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 22).fill()   // the Pokédex's red lid
        NSGraphicsContext.restoreGraphicsState()
        ("POKÉDEX" as NSString).draw(at: NSPoint(x: 12, y: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .heavy), .foregroundColor: NSColor.white, .kern: 1.6])
        (("No. " + entry.number) as NSString).draw(at: NSPoint(x: bounds.width - 12 - 46, y: 5), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.white])
        if shinySeen { ("★" as NSString).draw(at: NSPoint(x: 72, y: 4), withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor(srgbRed: 1, green: 0.88, blue: 0.3, alpha: 1)]) }
        if canShiny {   // the shiny preview switch
            let chip = NSBezierPath(roundedRect: shinyChip, xRadius: 8, yRadius: 8)
            (shinyOn ? NSColor(srgbRed: 1, green: 0.88, blue: 0.3, alpha: 1) : NSColor.white.withAlphaComponent(0.25)).setFill(); chip.fill()
            ("✦ Shiny" as NSString).draw(in: shinyChip.offsetBy(dx: 6, dy: 2), withAttributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .heavy), .foregroundColor: shinyOn ? Theme.ink : NSColor.white])
        }
        Theme.headerStroke.setStroke()
        card.lineWidth = 1
        card.stroke()

        // The "screen": a pale green-grey panel with the buddy's picture.
        let screen = NSRect(x: 10, y: 30, width: 72, height: 72)
        NSColor(srgbRed: 0.80, green: 0.88, blue: 0.82, alpha: 1).setFill()
        NSBezierPath(roundedRect: screen, xRadius: 8, yRadius: 8).fill()
        NSColor(srgbRed: 0.35, green: 0.45, blue: 0.40, alpha: 0.35).setStroke()
        let rim = NSBezierPath(roundedRect: screen.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        rim.lineWidth = 1
        rim.stroke()
        if let p = picture, p.size.width > 0, p.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: screen, xRadius: 8, yRadius: 8).addClip()
            let inner = screen.insetBy(dx: 2, dy: 2)
            let s = min(inner.width / p.size.width, inner.height / p.size.height)
            let size = NSSize(width: p.size.width * s, height: p.size.height * s)
            p.draw(in: NSRect(x: inner.midX - size.width / 2, y: inner.maxY - size.height, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        }

        let x: CGFloat = 92
        (entry.name as NSString).draw(with: NSRect(x: x, y: 32, width: bounds.width - x - 10, height: 22), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin],
                                      attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .semibold), .foregroundColor: Theme.ink])
        (entry.genus as NSString).draw(with: NSRect(x: x, y: 54, width: bounds.width - x - 10, height: 14), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin],
                                       attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.inkSoft])
        var px = x
        for pill in pills {
            pill.draw(in: NSRect(x: px, y: 74, width: pill.size.width, height: pill.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            px += pill.size.width + 5
        }
        (entry.generationName as NSString).draw(at: NSPoint(x: x, y: 96), withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: Theme.inkFaint])
    }
}
