import AppKit

/// The buddy list page that slides over the panel's home (opened by the pokéball): one top row (search field, franchise menu, add menu) and
/// a plain list of 52 pt rows. Browsing the Pokémon turns it into a Pokédex: entries are numbered with their types, and the buddy in use gets a slim
/// entry card on top. Built when the panel opens, freed when it closes; previews load as rows draw.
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
    private let filterPill = FilterPillView(frame: .zero)
    private let plusButton = RoundPlusView(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
    private var hintVisible = false
    private var animateLayout = false
    private var menuHolders: [MenuAction] = []
    private let searchCard = PanelCard()
    private let search = NSTextField()
    private let scroll = NSScrollView()
    private let list = FlippedView()
    private var detail: DexCardView?
    private var caughtOnly = false   // the Pokédex filter "Caught only" (not saved)
    private let count = NSTextField(labelWithString: "")   // "Caught N of total" over the Pokédex
    private var caught: [Int: CaughtRecord] = [:]
    private var encountered: Set<Int> = []
    private(set) var rows: [String: BuddyRowView] = [:]
    private(set) var items: [Entry] = []   // what the list shows; only the rows on screen exist as views
    private let pitch = BuddyRowView.height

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
        caught = app.dex.caught; encountered = app.dex.encountered
        count.font = .systemFont(ofSize: 11.5, weight: .semibold); count.textColor = Theme.inkSoft; count.isHidden = true
        addSubview(count)

        title.isHidden = true   // the page's Back bar names it
        hint.font = .systemFont(ofSize: 12, weight: .medium); hint.textColor = Theme.plum; hint.isHidden = true
        addSubview(title); addSubview(hint)
        addSubview(filterPill); addSubview(plusButton)
        filterPill.onTap = { [weak self] in self?.showFilterMenu() }
        plusButton.onTap = { [weak self] in self?.showAddMenu() }
        updateFilterPill()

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
        search.frame = NSRect(x: 30, y: 7, width: 100, height: 18)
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
        if dexMode, caughtOnly { out = out.filter { e in e.dex.map { caught[$0.id] != nil } ?? false } }
        if dexMode { out.sort { ($0.dex?.id ?? Int.max, $0.name) < ($1.dex?.id ?? Int.max, $1.name) } }
        return out
    }

    /// Rebuilds the chips, the dex card and the list (for a new filter, search text or pick).
    func rebuild() {
        updateFilterPill()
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
        count.isHidden = !dexMode
        if dexMode {
            let total = entries.filter { $0.franchise == filter && $0.dex != nil }.count
            let have = entries.filter { e in e.franchise == filter && (e.dex.map { caught[$0.id] != nil } ?? false) }.count
            count.stringValue = "Caught \(have) of \(total)" + (caughtOnly ? " · caught only" : "")
        }
        var y = CGFloat(items.count) * pitch
        if items.isEmpty {
            let none = NSTextField(labelWithString: dexMode && caughtOnly && query.isEmpty ? "Nothing caught yet." : query.isEmpty ? "No buddies here yet." : "No buddies found.")
            none.font = .systemFont(ofSize: 12, weight: .medium)
            none.textColor = Theme.inkSoft
            none.alignment = .center
            none.frame = NSRect(x: 0, y: 14, width: w, height: 18)
            list.addSubview(none)
            y = 50
        }
        list.frame = NSRect(x: 0, y: 0, width: w, height: y + 4)
        scroll.contentView.scroll(to: .zero)
        showVisibleRows()
        needsLayout = true
    }

    private func updateFilterPill() {
        filterPill.title = filter
        filterPill.active = filter != "All"
        filterPill.setAccessibilityValue(filter)
    }

    // MARK: Menus

    private func menu(_ build: (NSMenu, (String, Bool, String?, @escaping () -> Void) -> Void) -> Void, below v: NSView) {
        menuHolders = []
        let m = NSMenu(); m.autoenablesItems = false
        build(m) { [weak self] title, on, count, run in
            let h = MenuAction(run); self?.menuHolders.append(h)
            let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""); it.target = h; it.state = on ? .on : .off
            if let count {
                let para = NSMutableParagraphStyle(); para.tabStops = [NSTextTab(textAlignment: .right, location: 190)]
                let s = NSMutableAttributedString(string: title + "\t", attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: para])
                s.append(NSAttributedString(string: count, attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]))
                it.attributedTitle = s
            }
            m.addItem(it)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: v.bounds.height + 4), in: v)
    }

    /// Switches the list to the Pokémon franchise, if there is one.
    func showPokemon() { if let f = franchises.first(where: { isPokemon($0) }) { setFilter(f) } }

    private func setFilter(_ name: String) {
        filter = name
        app.panelFilter = name
        rebuild()
    }

    private func showFilterMenu() {
        menu({ m, add in
            add("All", filter == "All", nil) { [weak self] in self?.setFilter("All") }
            m.addItem(.separator())
            for f in franchises { let n = entries.filter { $0.franchise == f }.count; add(f, filter == f, "\(n)") { [weak self] in self?.setFilter(f) } }
            if dexMode {
                m.addItem(.separator())
                add("Caught only", caughtOnly, nil) { [weak self] in guard let self else { return }; self.caughtOnly.toggle(); self.rebuild() }
            }
        }, below: filterPill)
    }

    private func showAddMenu() {
        menu({ _, add in
            add("Add your own GIF…", false, nil) { [weak self] in self?.app.addFromPicker() }
            add("Import a sprite sheet…", false, nil) { [weak self] in self?.app.importFromPicker() }
        }, below: plusButton)
    }

    /// Scrolls so the buddy in use is in view (centred when it is far down), without animation.
    func revealCurrent() {
        guard let p = app.spritePath, let i = items.firstIndex(where: { $0.url.path == p }) else { return }
        layoutSubtreeIfNeeded()
        let h = scroll.contentView.bounds.height, y = CGFloat(i) * pitch
        guard y + pitch > h else { return }   // already visible at the top
        let maxY = max(0, list.frame.height - h)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(y - (h - pitch) / 2, 0), maxY)))
        scroll.reflectScrolledClipView(scroll.contentView)
        showVisibleRows()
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
            if let id = e.dex?.id, dexMode { row.dexState = app.dex.state(id, caught: caught, encountered: encountered) }
            row.onPin = { [weak self, weak row] in self?.togglePin(e.url.path, row) }
            row.isLast = i == items.count - 1
            row.frame.origin = NSPoint(x: 0, y: CGFloat(i) * pitch)
            list.addSubview(row)
            rows[e.url.path] = row
        }
    }

    /// "Tap the star on a buddy to pin it here": shown when the page was opened from an empty Quick Swap cell (or a short message such as "Quick Swap
    /// is full"). It goes away by itself after 4 s; the list shifts by 0.12 s (not with Reduce Motion).
    func showPinHint(_ on: Bool, text: String? = nil) {
        hintWork?.cancel()
        hint.stringValue = text ?? "Tap the star on a buddy to pin it here"
        let changed = hintVisible != on
        hintVisible = on; hint.isHidden = !on
        animateLayout = changed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        needsLayout = true
        if on {
            let w = DispatchWorkItem { [weak self] in self?.showPinHint(false) }
            hintWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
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

    /// Escape clears the search first; with nothing typed it goes on (the page goes back, then the panel closes).
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.cancelOperation(_:)), !search.stringValue.isEmpty else { return false }
        search("")
        return true
    }

    func controlTextDidChange(_ obj: Notification) {
        query = search.stringValue
        rebuild()
    }

    #if SELFTEST
    /// For the self-test: the mode, the number of rows, whether the entry card shows, and the first three dex numbers.
    var testInfo: String {
        let nums = shown.prefix(3).map { $0.dex?.number ?? "-" }.joined(separator: ",")
        return "mode=\(dexMode ? "pokedex" : "plain") filter=\(filter) cards=\(detail != nil ? 1 : 0) first=\(nums) chips=\(franchises.count)"
    }
    #endif

    // MARK: Layout

    deinit { NotificationCenter.default.removeObserver(self) }

    override func layout() {
        super.layout()
        let w = bounds.width - 20
        let pillW = FilterPillView.width(for: filter)
        let top: CGFloat = 10, gap: CGFloat = 8
        plusButton.frame = NSRect(x: 10 + w - 32, y: top, width: 32, height: 32)
        filterPill.frame = NSRect(x: plusButton.frame.minX - gap - pillW, y: top, width: pillW, height: 32)
        searchCard.frame = NSRect(x: 10, y: top, width: filterPill.frame.minX - gap - 10, height: 32)
        var y = top + 32 + 6
        hint.frame = NSRect(x: 12, y: y, width: w, height: 16)
        if hintVisible { y += 20 }
        y += 4
        if !count.isHidden { count.frame = NSRect(x: 12, y: y, width: w, height: 16); y += 20 }
        var detailFrame: NSRect?
        if detail != nil { detailFrame = NSRect(x: 10, y: y, width: w, height: DexCardView.height); y += DexCardView.height + 10 }
        let scrollFrame = NSRect(x: 10, y: y, width: w, height: max(0, bounds.height - y - 10))
        if animateLayout {
            animateLayout = false
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.12
                if let detailFrame { detail?.animator().frame = detailFrame }
                scroll.animator().frame = scrollFrame
            }
        } else {
            if let detailFrame { detail?.frame = detailFrame }
            scroll.frame = scrollFrame
        }
        showVisibleRows()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One buddy: a 40 pt preview tile, the name and a second line (the franchise, or No. 384 and the type pills for a Pokémon). Borderless at rest
/// with a hairline under it; the one in use has a red wash and ring. Always 52 pt high.
final class BuddyRowView: NSView {
    static let height: CGFloat = 52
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
    /// Seen in the wild (a grey ball), caught (a red ball) or caught shiny (with a gold star).
    var dexState: DexState = .unknown {
        didSet {
            guard dexState != oldValue else { return }
            needsDisplay = true
            setAccessibilityHelp(dexState == .seen ? "Seen in the wild" : dexState == .caught ? "Caught" : dexState == .shinyCaught ? "Caught, shiny" : "")
        }
    }
    var checked: Bool { didSet { if checked != oldValue { needsDisplay = true; setAccessibilityValue(checked ? "selected" : nil) } } }
    var pinned: Bool { didSet { if pinned != oldValue { needsDisplay = true } } }
    var onPin: (() -> Void)?
    var isLast = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var starRect: NSRect { NSRect(x: bounds.width - 32, y: (bounds.height - 22) / 2, width: 22, height: 22) }
    private var hover = false { didSet { needsDisplay = true } }

    init(entry: BuddyPickerView.Entry, width: CGFloat, checked: Bool, pinned: Bool = false, onPick: @escaping () -> Void) {
        self.entry = entry; self.checked = checked; self.pinned = pinned; self.onPick = onPick
        pills = (entry.dex?.types ?? []).map { typePill($0, height: 13) }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(entry.name)
        setAccessibilityValue(checked ? "selected" : nil)
        toolTip = entry.dex.map { $0.genus.isEmpty ? entry.name : "\(entry.name): \($0.genus)" } ?? entry.name
        if let d = entry.dex, !d.genus.isEmpty { setAccessibilityHelp(d.genus) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        if checked { ToggleControl.ballRed.withAlphaComponent(0.12).setFill(); card.fill(); ToggleControl.ballRed.withAlphaComponent(0.85).setStroke(); card.lineWidth = 1.5; card.stroke() }
        else if hover || pressed { NSColor.white.withAlphaComponent(pressed ? 0.5 : 0.35).setFill(); card.fill() }
        else if !isLast {   // a hairline between rows, from the text edge
            Theme.cardStroke.setFill()
            NSRect(x: 56, y: bounds.height - 1, width: bounds.width - 56 - 8, height: 1).fill()
        }

        let tile = NSRect(x: 6, y: (bounds.height - 40) / 2, width: 40, height: 40)
        NSColor.black.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8).fill()
        if picture == nil { loadPicture() }
        if let p = picture, p.size.width > 0, p.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8).addClip()   // square portraits take the tile's corners
            let s = min(tile.width / p.size.width, tile.height / p.size.height)
            let size = NSSize(width: p.size.width * s, height: p.size.height * s)
            p.draw(in: NSRect(x: tile.midX - size.width / 2, y: tile.maxY - size.height, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        }

        let x: CGFloat = 56
        let right = bounds.width - 40 - (checked ? 20 : 0)
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: Theme.ink]
        let subAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .regular), .foregroundColor: Theme.inkSoft]
        let secondary = entry.dex.map { "No. \($0.number)" } ?? entry.franchise
        (entry.name as NSString).draw(with: NSRect(x: x, y: 8, width: right - x, height: 18), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: nameAttrs)
        let sw = ceil((secondary as NSString).size(withAttributes: subAttrs).width)
        (secondary as NSString).draw(with: NSRect(x: x, y: 28, width: min(sw, right - x), height: 15), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: subAttrs)
        var px = x + sw + 6
        for pill in pills where px + pill.size.width <= right {
            pill.draw(in: NSRect(x: px, y: 28.5, width: pill.size.width, height: pill.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            px += pill.size.width + 4
        }
        if (NSApp.delegate as? AppDelegate)?.isShiny(entry.url.path) == true {   // a tiny sparkle on buddies that show their shiny colours
            if let s = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Shiny")?.withSymbolConfiguration(.init(pointSize: 9, weight: .heavy).applying(.init(paletteColors: [NSColor(srgbRed: 0.95, green: 0.7, blue: 0.05, alpha: 1)]))) {
                s.draw(in: NSRect(x: tile.maxX - 11, y: tile.minY + 1, width: 10, height: 10), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        if dexState != .unknown {   // a small ball on the tile's lower corner
            let r = NSRect(x: tile.maxX - 11, y: tile.maxY - 11, width: 12, height: 12)
            pokeballIcon(side: 12, state: dexState == .seen ? .home : .out).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if dexState == .shinyCaught, let s = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 7, weight: .heavy).applying(.init(paletteColors: [NSColor(srgbRed: 0.95, green: 0.7, blue: 0.05, alpha: 1)]))) {
                s.draw(in: NSRect(x: tile.minX + 1, y: tile.maxY - 9, width: 8, height: 8), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        if checked {
            pokeballIcon(side: 14).draw(in: NSRect(x: bounds.width - 54, y: (bounds.height - 14) / 2, width: 14, height: 14), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if hover || pinned, let s = NSImage(systemSymbolName: pinned ? "star.fill" : "star", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [pinned ? ToggleControl.ballRed : Theme.inkSoft]))) {
            let r = starRect
            s.draw(in: NSRect(x: r.midX - s.size.width / 2, y: r.midY - s.size.height / 2, width: s.size.width, height: s.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pressed = false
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


/// The franchise filter: a 32 pt pill with the current filter and an up-down chevron; red on a light red wash while a franchise is chosen.
final class FilterPillView: NSView {
    var title = "All" { didSet { needsDisplay = true } }
    var active = false { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    static func width(for title: String) -> CGFloat { min(max(ceil((title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width) + 40, 62), 124) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.popUpButton); setAccessibilityLabel("Franchise")
        toolTip = "Show one franchise"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 16, yRadius: 16)
        if active { ToggleControl.ballRed.withAlphaComponent(pressed ? 0.2 : 0.12).setFill() }
        else { Theme.buttonFill.setFill() }
        path.fill()
        if !active, hover || pressed { NSColor.white.withAlphaComponent(pressed ? 0.25 : 0.55).setFill(); path.fill() }
        (active ? ToggleControl.ballRed.withAlphaComponent(0.4) : Theme.headerStroke).setStroke(); path.lineWidth = 1; path.stroke()
        let ink = active ? ToggleControl.ballRed : Theme.ink
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(with: NSRect(x: 12, y: (bounds.height - 15) / 2, width: bounds.width - 34, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                 attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: ink, .paragraphStyle: para])
        if let c = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 9, weight: .bold).applying(.init(paletteColors: [active ? ToggleControl.ballRed : Theme.inkSoft]))) {
            c.draw(in: NSRect(x: bounds.width - 12 - c.size.width, y: (bounds.height - c.size.height) / 2, width: c.size.width, height: c.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if window?.firstResponder === self { let f = NSBezierPath(roundedRect: bounds.insetBy(dx: -1, dy: -1), xRadius: 17, yRadius: 17); NSColor.keyboardFocusIndicatorColor.setStroke(); f.lineWidth = 2; f.stroke() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true; onTap?(); pressed = false }   // the menu opens on press, like a pop-up button
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func keyDown(with event: NSEvent) { if [36, 49, 76].contains(event.keyCode) { onTap?() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
}

/// The round 32 pt + beside the search field; opens the add menu.
final class RoundPlusView: NSView {
    var onTap: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.menuButton); setAccessibilityLabel("Add a buddy")
        toolTip = "Add your own GIF or sprite sheet"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        (hover ? NSColor.white.withAlphaComponent(0.55) : Theme.buttonFill).setFill(); NSBezierPath(ovalIn: r).fill()
        Theme.headerStroke.setStroke(); let o = NSBezierPath(ovalIn: r); o.lineWidth = 1; o.stroke()
        if let s = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [Theme.ink]))) {
            s.draw(in: NSRect(x: bounds.midX - s.size.width / 2, y: bounds.midY - s.size.height / 2, width: s.size.width, height: s.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseDown(with event: NSEvent) { onTap?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { if [36, 49, 76].contains(event.keyCode) { onTap?() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { onTap?(); return true }
}

/// The Pokédex entry of the buddy in use, slimmed to one 64 pt row: portrait, name and number with the type pills, and the shiny switch.
final class DexCardView: NSView {
    static let height: CGFloat = 64
    override var isFlipped: Bool { true }
    private let entry: PokedexEntry
    private let picture: NSImage?
    private let pills: [NSImage]
    var shinySeen = false                 // a lucky shiny was found: a star beside the name
    var canShiny = false, shinyOn = false // this buddy has shiny art; whether it shows it
    var onShiny: (() -> Void)?
    private var shinyChip: NSRect { NSRect(x: bounds.width - 10 - 58, y: (bounds.height - 22) / 2, width: 58, height: 22) }

    override func mouseUp(with event: NSEvent) {
        if canShiny, shinyChip.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)) { onShiny?() }
    }
    override func resetCursorRects() { if canShiny { addCursorRect(shinyChip, cursor: .pointingHand) } }

    init(entry: PokedexEntry, preview: CGImage?, width: CGFloat) {
        self.entry = entry
        picture = preview.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        pills = entry.types.map { typePill($0, height: 13) }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        setAccessibilityElement(true)
        setAccessibilityLabel("Pokédex entry \(entry.number), \(entry.name)")
        setAccessibilityValue(entry.genus)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.white.withAlphaComponent(0.5).setFill(); card.fill()
        Theme.headerStroke.setStroke(); card.lineWidth = 1; card.stroke()
        let screen = NSRect(x: 8, y: 8, width: 48, height: 48)
        NSColor(srgbRed: 0.80, green: 0.88, blue: 0.82, alpha: 1).setFill()
        NSBezierPath(roundedRect: screen, xRadius: 8, yRadius: 8).fill()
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
        let x: CGFloat = 66, right = canShiny ? shinyChip.minX - 8 : bounds.width - 10
        (entry.name + (shinySeen ? " ★" : "") as NSString).draw(with: NSRect(x: x, y: 10, width: right - x, height: 18), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin],
                                      attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: Theme.ink])
        let sub: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: Theme.inkSoft]
        let num = "No. \(entry.number)"
        (num as NSString).draw(at: NSPoint(x: x, y: 33), withAttributes: sub)
        var px = x + ceil((num as NSString).size(withAttributes: sub).width) + 6
        for pill in pills where px + pill.size.width <= right {
            pill.draw(in: NSRect(x: px, y: 33.5, width: pill.size.width, height: pill.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            px += pill.size.width + 4
        }
        if canShiny {
            let chip = NSBezierPath(roundedRect: shinyChip, xRadius: 11, yRadius: 11)
            (shinyOn ? NSColor(srgbRed: 1, green: 0.88, blue: 0.3, alpha: 1) : NSColor.white.withAlphaComponent(0.6)).setFill(); chip.fill()
            (shinyOn ? NSColor.clear : Theme.cardStroke).setStroke(); chip.lineWidth = 1; chip.stroke()
            ("✦ Shiny" as NSString).draw(in: shinyChip.offsetBy(dx: 8, dy: 4.5), withAttributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: Theme.ink])
        }
    }
}
