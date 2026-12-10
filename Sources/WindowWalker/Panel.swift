import AppKit

/// The settings surface: a popover under the pokéball, in PokeBar's format (cream paper, translucent cards, round header buttons).
/// It opens on a short home screen (a header card with the buddy, its status and three round buttons; a card with the Speed and Size
/// sliders; a card with one row per topic); tapping a row slides in that page under a Back bar (see `PanelTabs.swift`). The pokéball
/// button widens the popover with the buddy picker (`BuddyPicker.swift`). Everything is built when it opens and freed when it
/// closes, so it costs nothing while closed.
final class PanelController: NSObject, NSPopoverDelegate {
    private unowned let app: AppDelegate
    private var popover: NSPopover?
    private(set) var view: PanelView?
    var isShown: Bool { popover?.isShown == true }

    init(app: AppDelegate) { self.app = app }

    private var closedByBallClick: CFTimeInterval = 0   // the popover just closed because the click landed on the ball itself
    func toggle() {
        if isShown { close(); return }
        if CACurrentMediaTime() - closedByBallClick < 0.6 { closedByBallClick = 0; return }   // that click is what closed it: do not open it again
        show()
    }

    func show() {
        guard !isShown, let button = app.statusItem.button else { return }
        app.panelWillOpen()
        let v = PanelView(app: app)
        let vc = NSViewController()
        vc.view = v
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient          // a click outside or Esc closes it; switches and sliders never do
        p.animates = false               // opens instantly
        p.delegate = self
        p.contentSize = v.preferredSize
        v.onSize = { [weak p] size in p?.contentSize = size }   // the popover glides to the new height when the tab changes
        popover = p
        view = v
        NSApp.activate(ignoringOtherApps: true)
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // If the icon has no place on screen (a crowded menu bar hides it behind the notch) nothing shows: let everything go again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak p] in
            guard let self, let p, self.popover === p, !p.isShown else { return }
            p.contentViewController = nil
            self.popover = nil
            self.view = nil
            self.app.panelDidClose()
        }
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        if let b = app.statusItem.button, let w = b.window, w.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) {
            closedByBallClick = CACurrentMediaTime()   // a click outside closes a transient popover on mouse-down; the ball's own action follows on mouse-up
        }
        popover?.contentViewController = nil
        popover = nil
        view = nil
        app.panelDidClose()
    }

    /// Rebuilds the open panel in place (same tab and scroll position) after something changed that many rows depend on.
    func reload() { view?.reload(); app.settingsWindow?.rebuildPage() }
    /// Cheap live refresh (status line, quick toggles) for state that changes while the panel is open.
    func refreshLive() { view?.refreshLive() }
}

final class PanelView: NSView {
    /// Width of one column of cards (rows are built at this width); the panel adds the cream margin around it.
    static let width: CGFloat = 396
    private unowned let app: AppDelegate
    private var hero: HeroView!
    private var quick: QuickSwapView!
    private var sliders: [SliderRowView] = []
    private var sliderCard = PanelCard()
    private var contentCard = PanelCard()
    private var backBar: BackBarView!
    private let scroll = NSScrollView()
    private var home: FlippedView!
    private(set) var picker: BuddyPickerView?
    private(set) var tabs: [(title: String, view: FlippedView)] = []   // every page (the home screen is separate)
    private var stack: [Int] = []          // pages slid in on top of home, last = the one showing; empty = home
    private(set) var pickerOpen = false
    private var gamesPicker: GamesPickerView?
    private(set) var gamesOpen = false
    private var topHeight: CGFloat = 0     // the header (or Back bar) plus, at home, the slider card
    var onSize: ((NSSize) -> Void)?

    override var isFlipped: Bool { true }
    override var appearance: NSAppearance? { get { Theme.light } set {} }   // PokeBar's look is a fixed light one

    /// Index of the page showing, or -1 on the home screen.
    var selected: Int { stack.last ?? -1 }
    private var atHome: Bool { stack.isEmpty }

    init(app: AppDelegate) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width + 2 * Theme.pad, height: 400))
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = Theme.radius
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.masksToBounds = true
        build()
        frame.size = preferredSize
        layoutCards()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// All the switch rows on every page (the self-test clicks them by title).
    var switchRows: [SwitchRowView] { tabs.flatMap { Self.collect($0.view) } }
    private static func collect(_ v: NSView) -> [SwitchRowView] { (v as? SwitchRowView).map { [$0] } ?? v.subviews.flatMap(collect) }
    private static func navRows(_ v: NSView) -> [NavRowView] { (v as? NavRowView).map { [$0] } ?? v.subviews.flatMap(navRows) }

    private var content: FlippedView { atHome ? home : tabs[stack.last!].view }

    /// Tallest the content card may be: what fits on the screen under the header cards.
    private var maxContent: CGFloat {
        let screen = (NSScreen.screens.first?.visibleFrame.height ?? 800)
        return min(max(screen - topHeight - 2 * Theme.pad - Theme.gap - 150, 200), 520)
    }
    private var contentHeight: CGFloat { min(content.frame.height, maxContent) }

    #if SELFTEST
    var headerHeightForTest: CGFloat { topHeight }
    var contentHeightForTest: CGFloat { content.frame.height }
    var currentTitle: String { atHome ? "home" : tabs[stack.last!].title }
    /// All the text on the home screen (hints, titles, summaries), joined.
    var homeTextForTest: String { Self.texts(home).joined(separator: " | ") }
    var pickerRowCountForTest: Int { picker?.items.count ?? 0 }
    var pickerTitleForTest: String { picker.map { Self.texts($0).joined(separator: " | ") } ?? "" }
    var sliderCountForTest: Int { sliders.count }
    private static func texts(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts) }
    #endif

    var preferredSize: NSSize {
        let w = 2 * Theme.pad + Self.width + (pickerOpen || gamesOpen ? Theme.gap + Self.width : 0)
        let left = Theme.pad + topHeight + Theme.gap + contentHeight + Theme.pad
        return NSSize(width: w, height: pickerOpen ? max(left, 480) : gamesOpen ? max(left, 300) : left)   // the picker wants room for its list
    }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        sliders = []
        let W = Self.width

        addSubview(sliderCard)
        addSubview(contentCard)

        // Who is out, what they are doing, and the three round buttons.
        let current = app.spritePath.map { URL(fileURLWithPath: $0) }
        let dot = app.statusDot()
        let hero = HeroView(width: W, name: current.map { spriteDisplayName($0.path) } ?? "No buddy yet",
                            status: app.statusText(), statusColor: dot.0, pulsing: dot.1, preview: current.flatMap { previewImage(for: $0) }, on: app.enabled,
                            pinned: app.currentIsPinned)
        hero.onPicker = { [weak self] in self?.setPicker(open: !(self?.pickerOpen ?? false)) }
        hero.onPortraitTap = { [weak self] in   // a sleeping buddy wakes; otherwise the studio opens on this buddy
            guard let self else { return }
            if self.app.walker.asleep {
                self.app.wakeSprite()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refreshLive() }
            } else if let p = self.app.spritePath { self.app.openSettings(); self.app.settingsWindow?.editBuddy(p) }
        }
        hero.setSleeping(app.walker.asleep, glow: app.sleepGlow())
        hero.onSettings = { [weak self] in self?.app.openSettings() }
        hero.onPin = { [weak self] in
            guard let self, let p = self.app.spritePath else { return }
            let name = spriteDisplayName(p), before = self.app.quickSwaps
            switch self.app.togglePin(p) {
            case .pinned: self.quick.refresh(); self.quick.toast("Pinned \(name)", undo: { [weak self] in self?.app.setQuickSwaps(before); self?.quick.refresh(); self?.hero.setPinned(self?.app.currentIsPinned ?? false) })
            case .unpinned: self.quick.refresh(); self.quick.toast("Removed \(name)", undo: { [weak self] in self?.app.setQuickSwaps(before); self?.quick.refresh(); self?.hero.setPinned(self?.app.currentIsPinned ?? false) })
            case .full: self.quick.toast("Quick Swap is full (6). Remove one first")
            }
            self.hero.setPinned(self.app.currentIsPinned)
        }
        hero.onStatus = app.statusAction()
        addSubview(hero)
        self.hero = hero
        let q = QuickSwapView(app: app, width: W)   // the saved buddies for one-click swaps, right under the header
        q.onSwap = { [weak self] path in self?.app.useSprite(path); self?.refreshLive(); self?.picker?.setChecked(path) }
        q.onChanged = { [weak self] in self?.hero.setPinned(self?.app.currentIsPinned ?? false) }
        q.onAdd = { [weak self] in self?.setPicker(open: true) }
        q.onEdit = { [weak self] path in self?.app.openSettings(); self?.app.settingsWindow?.editBuddy(path) }
        addSubview(q)
        quick = q
        applyHeroAction()

        // The Speed slider used every day (each buddy remembers its own); Size lives in the studio.
        for row in [
            SliderRowView(title: "Speed", low: "tortoise.fill", high: "hare.fill", range: speedRange, value: Double(app.walker.speed), width: W,
                          format: { Words.speed($0) }) { [weak app] v in app?.setSpeed(v) },
        ] {
            row.autoresizingMask = []   // the panel sets its frame itself; a resize of the popover must not stretch it twice
            addSubview(row)
            sliders.append(row)
        }

        backBar = BackBarView(width: W) { [weak self] in self?.back() }
        addSubview(backBar)

        addSubview(scroll)
        let built = app.panelPages(width: W) { [weak self] title in self?.push(title) }
        home = built.home
        tabs = built.pages
        stack = stack.filter { tabs.indices.contains($0) }

        picker?.removeFromSuperview()
        let p = BuddyPickerView(app: app, width: W)
        picker = p
        p.isHidden = !pickerOpen
        addSubview(p)
        gamesPicker?.removeFromSuperview()
        let g = GamesPickerView(app: app, width: W)
        gamesPicker = g
        g.isHidden = !gamesOpen
        addSubview(g)
        applyMode()
    }

    /// Shows the home screen or the top page of the stack: header, scroll content, Back bar.
    private func applyMode() {
        hero.isHidden = !atHome
        quick.isHidden = !atHome
        sliders.forEach { $0.isHidden = !atHome }
        sliderCard.isHidden = !atHome
        backBar.isHidden = atHome
        let sliderH = sliders.reduce(0) { $0 + $1.frame.height }
        topHeight = atHome ? HeroView.height + Theme.gap + QuickSwapView.height + Theme.gap + sliderH : BackBarView.height
        if let top = stack.last {
            let parent = stack.count > 1 ? tabs[stack[stack.count - 2]].title : "Home"
            backBar.set(title: tabs[top].title, parent: parent)
        }
        scroll.documentView = content
        for r in Self.navRows(home) + tabs.flatMap({ Self.navRows($0.view) }) { r.refresh?() }
        needsLayout = true
        needsDisplay = true
    }

    /// Frames of every card, from the current page and picker state.
    private func layoutCards() {
        let pad = Theme.pad, W = Self.width, gap = Theme.gap
        var y = pad
        if atHome {
            hero.frame = NSRect(x: pad, y: y, width: W, height: HeroView.height)
            y += HeroView.height + gap
            quick.frame = NSRect(x: pad, y: y, width: W, height: QuickSwapView.height)
            y += QuickSwapView.height + gap
            let sliderH = sliders.reduce(0) { $0 + $1.frame.height }
            sliderCard.frame = NSRect(x: pad, y: y, width: W, height: sliderH)
            var sy = y
            for s in sliders { s.frame = NSRect(x: pad, y: sy, width: W, height: s.frame.height); sy += s.frame.height }
            y += sliderH + gap
        } else {
            backBar.frame = NSRect(x: pad, y: y, width: W, height: BackBarView.height)
            y += BackBarView.height + gap
        }
        let h = contentHeight
        contentCard.frame = NSRect(x: pad, y: y, width: W, height: h)
        scroll.frame = contentCard.frame
        if let doc = scroll.documentView { doc.frame.size.width = W }
        if let picker {
            picker.frame = NSRect(x: pad + W + gap, y: pad, width: W, height: preferredSize.height - 2 * pad)
            picker.isHidden = !pickerOpen
        }
        if let g = gamesPicker {
            g.frame = NSRect(x: pad + W + gap, y: pad, width: W, height: max(preferredSize.height - 2 * pad, 0))
            g.isHidden = !gamesOpen
        }
    }

    private func transition(animated: Bool) {
        applyMode()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        frame.size = preferredSize
        layoutCards()
        if animated {   // a quick fade in while the popover glides to the new height
            let t = content
            t.wantsLayer = true
            t.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.2; t.animator().alphaValue = 1 }
        }
        onSize?(preferredSize)
    }

    /// Opens or closes the buddy picker beside the panel (the popover widens).
    func setPicker(open: Bool) {
        guard open != pickerOpen else { return }
        if open { gamesOpen = false; gamesPicker?.isHidden = true }
        pickerOpen = open
        picker?.isHidden = !open
        frame.size = preferredSize
        layoutCards()
        needsDisplay = true
        onSize?(preferredSize)
        if open { window?.makeFirstResponder(nil) }
    }

    /// Opens or closes the games picker in the same column (the buddy picker closes).
    func setGames(open: Bool) {
        guard open != gamesOpen else { return }
        if open { pickerOpen = false; picker?.isHidden = true }
        gamesOpen = open
        gamesPicker?.isHidden = !open
        frame.size = preferredSize
        layoutCards()
        needsDisplay = true
        onSize?(preferredSize)
    }

    /// Moves the pokéball marker in the picker to the buddy that was just picked.
    func pickMarksChanged(to path: String?) { picker?.setChecked(path) }

    /// Slides a page in by title (from a row on the home screen or another page).
    func push(_ title: String, animated: Bool = true) {
        guard let i = tabs.firstIndex(where: { $0.title == title }), stack.last != i else { return }
        stack.append(i)
        transition(animated: animated)
    }

    func back(animated: Bool = true) {
        guard !stack.isEmpty else { return }
        stack.removeLast()
        transition(animated: animated)
    }

    /// Jumps straight to a page (index in `tabs`), with Back leading home; -1 = home. Used by the self-test renders.
    func select(_ i: Int, animated: Bool = true) {
        stack = tabs.indices.contains(i) ? [i] : []
        transition(animated: animated)
    }

    private func applyHeroAction() {
        if let a = app.heroAction() { hero?.setAction(symbol: a.symbol, label: a.label, tint: a.tint, pill: a.pill, onTap: a.run) }
        else { hero?.setAction(symbol: nil, label: "", tint: .clear, onTap: {}) }
    }

    func refreshLive() {
        let d = app.statusDot()
        hero?.setStatus(app.statusText(), color: d.0, pulsing: d.1)
        hero?.setOn(app.enabled)
        hero?.setPinned(app.currentIsPinned)
        hero?.onStatus = app.statusAction()
        hero?.setPicture(app.currentFace())
        hero?.setSleeping(app.walker.asleep, glow: app.sleepGlow())
        quick?.refresh()
        applyHeroAction()
        for r in Self.navRows(home) + tabs.flatMap({ Self.navRows($0.view) }) { r.refresh?() }
    }

    /// Rebuilds everything in place, keeping the page, the picker and the scroll position.
    func reload() {
        let offset = scroll.contentView.bounds.origin.y
        build()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scroll.reflectScrolledClipView(scroll.contentView)
        frame.size = preferredSize
        layoutCards()
        onSize?(preferredSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layoutCards()
    }

    override func draw(_ dirtyRect: NSRect) { Theme.paintPaper(in: bounds) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Cmd-1…6 swap to that Quick Swap cell while the panel is open.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, atHome, let c = event.charactersIgnoringModifiers, let n = Int(c), (1...6).contains(n) {
            if quick.swapToSlot(n - 1) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Esc on a page goes back (on the home screen the popover's own Esc closes it).
    override func cancelOperation(_ sender: Any?) { if atHome { app.panel.close() } else { back() } }
}
