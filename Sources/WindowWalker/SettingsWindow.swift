import AppKit

/// The full settings window: a page list on the left, the page in the middle and, on the right, a stage that shows the buddy the way
/// the old Pokémon games showed a summoned Pokémon (a grass platform, a flash of light). The stage plays any of the buddy's animations
/// (walk, idle, sleep, cheer, sad, pain, work, dance) so a change in the settings can be judged by eye. The popover keeps the quick
/// settings; this window is for everything else. It is built when opened and freed when closed.
/// The settings window: Cmd-W and an Esc nothing inside it used (the editors, the tour, a search field and the like take Esc first) close it
/// through the usual close button path, so unsaved studio changes still ask first.
final class SettingsPanelWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelOperation(nil) } else { super.keyDown(with: event) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" { performClose(nil); return true }
        return super.performKeyEquivalent(with: event)
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private unowned let app: AppDelegate
    private var window: NSWindow?
    private var root: SettingsRoot?
    var isOpen: Bool { window != nil }
    /// Set by `editBuddy` (a quick-swap slot's pencil): the studio is on another buddy than the bar's on purpose.
    private var editingOnPurpose = false
    /// The tray opens on its own: a settings window left open is put away (not closed, nothing is lost) and comes back with All Settings.
    func tuckAway() { window?.orderOut(nil) }

    init(app: AppDelegate) { self.app = app }

    func show(page: String? = nil) {
        if let window {
            if !editingOnPurpose, let bar = app.spritePath, let st = root?.stage, st.path != bar { st.showBuddy(bar) }   // a tucked-away editor still on the buddy that left
            window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); if let page { root?.select(page) }; return }
        let r = SettingsRoot(app: app)
        let w = SettingsPanelWindow(contentRect: NSRect(origin: .zero, size: r.frame.size), styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "WindowWalker Settings"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.appearance = Theme.light
        w.contentView = r
        w.delegate = self
        w.center()
        window = w; root = r
        if let page { r.select(page) }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// Closing with unsaved studio changes asks first.
    func windowShouldClose(_ sender: NSWindow) -> Bool { root?.stage.requestClose() ?? true }

    func windowWillClose(_ notification: Notification) {
        window?.orderOut(nil)   // gone for good: clicking the ball afterwards opens only the little panel
        window?.contentView = nil
        window?.delegate = nil
        window = nil; root = nil; editingOnPurpose = false
        BuddyRowView.dropMemory(); ThumbCache.drop()
    }

    /// The buddy, the size or a mood changed: redraw the stage (cheap).
    func refreshPreview() { root?.stage.reload() }
    func resynced(_ path: String) { root?.stage.resynced(path) }
    /// Settings > Help > Replay editor tour: opens the studio on the current buddy, Buddy tab, and starts the tour.
    func replayTour() {
        show(page: "Looks")
        if let p = app.spritePath { root?.stage.showBuddy(p) }
        root?.stage.replayTour()
    }
    /// Settings > Help > Replay hints: opens the studio and shows the right-click hint again.
    func replayHints() {
        show(page: "Looks")
        if let p = app.spritePath { root?.stage.showBuddy(p) }
        root?.stage.replayHints()
    }
    /// Opens the studio on another buddy (a quick-swap slot's edit button) without putting it on the bar.
    func editBuddy(_ path: String) { show(page: nil); editingOnPurpose = true; root?.stage.showBuddy(path) }
    /// The bar's buddy changed (called once the swap has been applied). An open editor that showed the buddy that left follows to the new one
    /// (asking about unsaved edits first); one opened on another buddy on purpose stays. Never opens or fronts the window.
    func buddyChanged(from old: String?, to new: String) {
        guard window != nil, let st = root?.stage else { return }
        let onPurpose = editingOnPurpose
        editingOnPurpose = false
        if !onPurpose || st.path == old, st.path != new { st.showBuddy(new) }
    }
    /// Many rows depend on a change: rebuild the page showing.
    func rebuildPage() { root?.rebuild() }
    #if SELFTEST
    func testBattlePage(_ path: String, _ pick: String) -> String {
        show(page: "Looks")
        guard let st = root?.stage else { return "closed" }
        let r = st.testBattlePage(path, pick)
        if !pick.isEmpty { st.testSaveEvents() }
        return r
    }
    #endif
    func close() { window?.close() }

    #if SELFTEST
    var stateForTest: String { root?.stateForTest ?? "closed" }
    func testSelect(_ page: String) { root?.select(page) }
    func tipsReport() -> String { root?.tipsReport ?? "TIPS none" }
    func sideReport() -> String { root?.sideReport ?? "SIDE none" }
    func toggleReactions() { root?.toggleReactions() }
    func resolve(_ t: String) -> String { root?.resolves(t) ?? "none" }
    func testMood(_ m: String) { root?.stage.testShow(m) }
    func testReaction(_ i: Int) { root?.stage.testReaction(i) }
    func testFace(_ f: Int) { root?.stage.testFace(f) }
    func testShowExtra(_ n: String) { root?.stage.testShow("x:" + n) }
    func testSpeed(_ v: Double) { root?.stage.testSpeed(v) }
    func testGroup(_ k: String) { root?.stage.testGroup(k) }
    func testEvent(_ id: String, _ key: String) { root?.stage.testEvent(id, key) }
    var eventsInfo: String { root?.stage.eventsInfo ?? "closed" }
    func testSync() { root?.stage.testSync() }
    var savedDim: Bool { root?.stage.savedDimForTest ?? true }
    func testSize(_ v: Double) { root?.stage.testSize(v) }
    func testLooks() -> String { root?.stage.testLooks() ?? "closed" }
    func testNumClick() -> String { root?.stage.testNumClick() ?? "closed" }
    func testFrames(_ c: String) { root?.stage.testFrames(c) }
    var framesReport: String { root?.stage.framesReport ?? "" }
    func layoutReport(_ what: String) -> String { root?.stage.layoutReport(what) ?? "LAYOUT none" }
    func testInteract(_ a: [String]) -> String { root?.stage.testInteract(a) ?? "INTERACT none" }
    func testSave() { root?.stage.testSave() }
    func testWheel(_ w: String) { root?.stage.testWheel(w) }
    func testCloseWheel() { root?.stage.testCloseWheel() }
    func testBubble(_ x: CGFloat, _ y: CGFloat) { root?.stage.testBubble(x, y) }
    func testStep(_ d: Int) { root?.stage.testStep(d) }
    func testSnapshot(_ p: String) { root?.stage.testSnapshot(p) }
    var dialogueForTest: String { root?.stage.dialogueForTest ?? "" }
    #endif
}

private final class SettingsRoot: NSView {
    static let sideW: CGFloat = 176, pageW: CGFloat = 396, stageW: CGFloat = 500
    unowned let app: AppDelegate
    let stage: StageView
    private var pages: [(title: String, view: FlippedView)] = []
    private var side: [(title: String, button: SideButton)] = []
    private var labels: [(text: String, view: SideLabel)] = []
    private var reactionsOpen = stored(UserDefaults.standard.object(forKey: "sidebarReactions"), 0...1, 1) >= 1
    private let scroll = NSScrollView()
    private var current = "Looks"
    private let index = SettingsSearch()
    private let searchField = NSSearchField()
    private var searchWork: DispatchWorkItem?
    private var searching = false
    override var isFlipped: Bool { true }
    override var appearance: NSAppearance? { get { Theme.light } set {} }

    init(app: AppDelegate) {
        self.app = app
        stage = StageView(app: app, frame: NSRect(x: 0, y: 0, width: Self.stageW, height: 560))
        let pad = Theme.pad
        super.init(frame: NSRect(x: 0, y: 0, width: Self.sideW + Self.pageW + Self.stageW + 2 * pad + 2 * Theme.gap + 24, height: 592))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = Theme.radius
        scroll.layer?.masksToBounds = true
        addSubview(scroll)
        addSubview(stage)
        searchField.placeholderString = "Search settings"
        searchField.font = .systemFont(ofSize: 12)
        searchField.target = self; searchField.action = #selector(searchChanged)
        searchField.setAccessibilityLabel("Search settings")
        addSubview(searchField)
        buildSide()
        rebuild()
        layoutAll()
    }

    /// Search: a 120 ms debounce (one one-shot work item), then the results list replaces the page; clearing the field brings the page back.
    @objc private func searchChanged() {
        searchWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.runSearch() }
        searchWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }
    private func runSearch() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { if searching { searching = false; select(current) }; return }
        searching = true
        let hits = index.search(q)
        let list = FlippedView(frame: NSRect(x: 0, y: 0, width: Self.pageW, height: 0))
        var y: CGFloat = 6
        if hits.isEmpty {
            let l = NSTextField(labelWithString: "Nothing matches \u{201C}\(q)\u{201D}")
            l.font = .systemFont(ofSize: 12); l.textColor = Theme.inkSoft; l.frame = NSRect(x: 20, y: 14, width: Self.pageW - 40, height: 18)
            list.addSubview(l); y = 44
        }
        for e in hits {
            let r = SearchResultRow(title: e.title, page: e.page, width: Self.pageW) { [weak self] in self?.reveal(e) }
            r.frame.origin = NSPoint(x: 0, y: y); list.addSubview(r); y += SearchResultRow.height
        }
        list.frame.size.height = y + 10
        scroll.documentView = list
        list.scroll(NSPoint(x: 0, y: 0))
        for s in side { s.button.isOn = false }
    }
    /// Opens the page of a result, scrolls to the row and lights it for a moment.
    private func reveal(_ e: SettingsSearch.Entry) {
        searchField.stringValue = ""; searching = false
        select(e.page)
        guard let doc = scroll.documentView else { return }
        doc.scroll(NSPoint(x: 0, y: max(0, e.row.frame.minY - 40)))
        let flash = NSView(frame: e.row.bounds); flash.wantsLayer = true
        flash.layer?.backgroundColor = ToggleControl.ballRed.withAlphaComponent(0.22).cgColor; flash.layer?.cornerRadius = 9
        e.row.addSubview(flash)
        NSAnimationContext.runAnimationGroup({ c in c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.01 : 1.4; flash.animator().alphaValue = 0 },
                                             completionHandler: { flash.removeFromSuperview() })
    }
    /// Cmd-F focuses the search field; Esc in it clears it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "f" {
            window?.makeFirstResponder(searchField); return true
        }
        return super.performKeyEquivalent(with: event)
    }
    func focusSearch() { window?.makeFirstResponder(searchField) }
    required init?(coder: NSCoder) { fatalError() }

    /// Sidebar: fixed section captions, then entries. `sub` entries belong to the Reactions disclosure; "More" is shown as "Settings".
    private static let order: [(title: String, symbol: String?, kind: String)] = [
        ("BUDDY", nil, "label"), ("Looks", "figure.walk", ""), ("Wardrobe", "tshirt", ""),
        ("REACTIONS", nil, "label"), ("Reactions", "bolt", "disclosure"),
        ("Developer", "terminal", "sub"), ("Media", "music.note", "sub"), ("Mac health", "heart.text.square", "sub"),
        ("Plug & files", "externaldrive", "sub"), ("Daily life", "sun.max.fill", "sub"),
        ("ROUTINES", nil, "label"), ("Time", "clock", ""),
        ("APP", nil, "label"), ("More", "gearshape", ""),
    ]
    private static let subTitles: Set<String> = ["Developer", "Media", "Mac health", "Plug & files", "Daily life"]
    /// Old titles that still resolve.
    private static let redirects = ["Fine-tune": "Looks"]

    private func buildSide() {
        for (t, sym, kind) in Self.order {
            if kind == "label" { let l = SideLabel(t); addSubview(l); labels.append((t, l)); continue }
            let shown = t == "More" ? "Settings" : t
            let b = SideButton(title: shown, symbol: sym, indent: kind == "sub") { [weak self] in self?.select(t) }
            if kind == "disclosure" {
                b.disclosure = reactionsOpen
                b.onToggle = { [weak self] in self?.setReactionsOpen(!(self?.reactionsOpen ?? true)) }
            }
            addSubview(b)
            side.append((t, b))
        }
    }

    private func setReactionsOpen(_ on: Bool) {
        reactionsOpen = on
        UserDefaults.standard.set(on ? 1 : 0, forKey: "sidebarReactions")
        side.first { $0.title == "Reactions" }?.button.disclosure = on
        layoutAll()
    }

    func rebuild() {
        let built = app.panelPages(width: Self.pageW) { [weak self] title in self?.select(title) }
        pages = built.pages
        index.rebuild(pages: pages)
        if searching { searchField.stringValue = ""; searching = false }
        select(current)
    }

    func select(_ requested: String) {
        let title = Self.redirects[requested] ?? requested
        guard let p = pages.first(where: { $0.title == title }) else { return }
        current = title
        if Self.subTitles.contains(title) && !reactionsOpen { setReactionsOpen(true) }   // a source page is open: show where it lives
        for s in side { s.button.isOn = s.title == title }
        let h = max(p.view.frame.height, 10)
        p.view.frame = NSRect(x: 0, y: 0, width: Self.pageW, height: h)
        scroll.documentView = p.view
        p.view.scroll(NSPoint(x: 0, y: 0))
    }

    private func layoutAll() {
        let pad = Theme.pad, h = frame.height
        searchField.frame = NSRect(x: pad, y: 36, width: Self.sideW, height: 24)   // below the traffic lights
        var y: CGFloat = 36 + 24 + 10
        for (t, _, kind) in Self.order {
            if kind == "label" {
                guard let l = labels.first(where: { $0.text == t })?.view else { continue }
                y += 6; l.frame = NSRect(x: pad, y: y, width: Self.sideW, height: 16); y += 18
                continue
            }
            guard let b = side.first(where: { $0.title == t })?.button else { continue }
            let hidden = kind == "sub" && !reactionsOpen
            b.isHidden = hidden
            if !hidden { b.frame = NSRect(x: pad, y: y, width: Self.sideW, height: 28); y += 29 }
        }
        let px = pad + Self.sideW + Theme.gap
        scroll.frame = NSRect(x: px, y: pad + 12, width: Self.pageW, height: h - 2 * pad - 12)
        stage.frame = NSRect(x: px + Self.pageW + Theme.gap, y: pad + 12, width: Self.stageW + 24, height: h - 2 * pad - 12)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.paintPaper(in: bounds)
        Theme.paintCard(in: scroll.frame.insetBy(dx: -1, dy: -1), fill: Theme.cardFill, stroke: Theme.cardStroke)
    }

    #if SELFTEST
    var stateForTest: String { "page=\(current) stage=\(stage.stateForTest) pages=\(pages.count) reactionsOpen=\(reactionsOpen)" }
    /// `settings side`: the captions, the entries (with whether they are clickable and visible) and the disclosure state.
    var sideReport: String {
        "SIDE labels=[\(labels.map(\.text).joined(separator: ","))] labelsClickable=\(labels.contains { $0.view.acceptsClicks }) entries=[\(side.filter { !$0.button.isHidden }.map(\.title).joined(separator: ","))] open=\(reactionsOpen) last=\(side.last.map { Int($0.button.frame.maxY) } ?? 0) height=\(Int(frame.height))"
    }
    /// Every fixed tip and every row subtitle with its length, and whether it breaks the copy rules (tip <= 60, subtitle <= 40, no full stop).
    var tipsReport: String {
        func walk(_ v: NSView, _ f: (NSView) -> Void) { f(v); v.subviews.forEach { walk($0, f) } }
        var subs: [String] = []
        for p in pages { walk(p.view) { if let r = $0 as? SwitchRowView, let t = r.subtitleText, !t.isEmpty { subs.append(t) } } }
        let badTips = Tips.all.filter { $0.count > 60 || $0.hasSuffix(".") }
        let badSubs = subs.filter { $0.count > 40 || $0.hasSuffix(".") }
        return "TIPS tips=\(Tips.all.count) badTips=\(badTips) subtitles=\(subs.count) badSubtitles=\(badSubs) longest=\(Tips.all.map(\.count).max() ?? 0)"
    }
    func toggleReactions() { setReactionsOpen(!reactionsOpen) }
    func resolves(_ t: String) -> String { select(t); return current }
    #endif
}

/// A section caption in the sidebar: small caps, not clickable.
private final class SideLabel: NSView {
    private let text: String
    var acceptsClicks: Bool { false }
    override var isFlipped: Bool { true }
    init(_ t: String) { text = t; super.init(frame: .zero); setAccessibilityElement(false) }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        (text as NSString).draw(at: NSPoint(x: 10, y: 2), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy), .foregroundColor: Theme.inkSoft.withAlphaComponent(0.8), .kern: 1.2])
    }
}

private final class SideButton: NSView {
    var isOn = false { didSet { needsDisplay = true } }
    var disclosure: Bool? { didSet { needsDisplay = true } }   // nil = no chevron; true = open
    var onToggle: (() -> Void)?
    private let title: String, symbol: String?, indent: Bool, onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    init(title: String, symbol: String?, indent: Bool, onTap: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.indent = indent; self.onTap = onTap
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseDown(with event: NSEvent) {
        if disclosure != nil, convert(event.locationInWindow, from: nil).x > bounds.width - 30 { onToggle?(); return }
        onTap()
        if disclosure == false { onToggle?() }   // opening Reactions expands it
    }
    override func draw(_ dirtyRect: NSRect) {
        if let d = disclosure, let img = NSImage(systemSymbolName: d ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold).applying(.init(paletteColors: [Theme.inkSoft]))) {
            img.draw(at: NSPoint(x: bounds.width - 22, y: (bounds.height - img.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
        }
        if isOn { Theme.paintCard(in: bounds, fill: NSColor.white.withAlphaComponent(0.6), stroke: Theme.headerStroke, radius: 9) }
        else if hover { Theme.paintCard(in: bounds, fill: NSColor.white.withAlphaComponent(0.25), stroke: .clear, radius: 9) }
        let x: CGFloat = indent ? 26 : 10
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [isOn ? ToggleControl.ballRed : Theme.inkSoft]))) {
            img.draw(at: NSPoint(x: x, y: (bounds.height - img.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: indent ? 12.5 : 13, weight: isOn ? .semibold : .regular),
                                                    .foregroundColor: indent && !isOn ? Theme.inkSoft : Theme.ink]
        (title as NSString).draw(at: NSPoint(x: x + 24, y: (bounds.height - 16) / 2), withAttributes: attrs)
    }
}
