import AppKit

/// The panel under the pokéball, in PokeBar's format (cream paper, translucent cards, round header buttons): one 396 pt column that never changes
/// width. Home, top to bottom: the header card (buddy, status, pin star, Buddies), banners for strain and issues, Quick Swap,
/// Controls (Speed and the daily pills), the System card and a slim footer (Settings…, Hide buddy, Quit). The pokéball and the Games pill slide a page
/// over the home content in the same column (the buddy list, the games) under a Back bar. Everything is built when it opens and freed when it closes,
/// so it costs nothing while closed.
final class PanelController: NSObject, NSPopoverDelegate {
    private unowned let app: AppDelegate
    private var popover: NSPopover?
    private(set) var view: PanelView?
    var isShown: Bool { popover?.isShown == true }

    init(app: AppDelegate) { self.app = app }

    private var keyMonitor: Any?   // Esc while the tray is open, even when nothing has keyboard focus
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
        v.onSize = { [weak p] size in p?.contentSize = size }   // the height follows the System card opening / closing and banners coming and going
        popover = p
        view = v
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.keyCode == 53, let v = self.view, e.window === v.window else { return e }
            if let t = v.window?.firstResponder as? NSText, !t.string.isEmpty { return e }   // a search field with text clears first
            v.cancelOperation(nil)
            return nil
        }
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        v.window?.makeFirstResponder(nil)   // focus on nothing: no field outlines when it opens
        DispatchQueue.main.async { [weak self, weak p] in if let self, let p, self.popover === p { self.app.panelDidShow() } }   // next turn: the build's stall is over
        // If the icon has no place on screen (a crowded menu bar hides it behind the notch) nothing shows: let everything go again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak p] in
            guard let self, let p, self.popover === p, !p.isShown else { return }
            if let m = self.keyMonitor { NSEvent.removeMonitor(m); self.keyMonitor = nil }
            p.contentViewController = nil
            self.popover = nil
            self.view = nil
            self.app.panelDidClose()
        }
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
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
    private var controls: ControlsView!
    private var sliders: [SliderRowView] { controls.map { [$0.speed] } ?? [] }
    private var banners: [BannerView] = []
    private var footer: FooterView!
    private var contentCard = PanelCard()
    private var backBar: BackBarView!
    private let scroll = NSScrollView()
    private var home: FlippedView!
    private var system: MetricsView? { home?.subviews.compactMap { $0 as? MetricsView }.first }
    private(set) var picker: BuddyPickerView?
    private(set) var tabs: [(title: String, view: FlippedView)] = []   // the settings pages (the self-test reads their rows; the Settings window shows them)
    private var stack: [Int] = []          // a settings page slid in on top of home (self-test only), last = the one showing; empty = home
    private(set) var pickerOpen = false
    private var gamesPicker: GamesPickerView?
    private(set) var gamesOpen = false
    private var shownBannerSignature = ""
    private var bannerSignature: String { (app.strainActive && !dismissedStrain ? (app.strainCause?.sentence ?? "") : "") + "|" + app.issues.prefix(3).map { $0.id.uuidString }.joined() + "\(app.issues.count)" }
    private var dismissedStrain = false    // the strain banner's close button; it comes back with the next strain
    private var topHeight: CGFloat = 0     // what sits above the scrolling card (home) or the Back bar (a page)
    var onSize: ((NSSize) -> Void)?

    override var isFlipped: Bool { true }
    override var appearance: NSAppearance? { get { Theme.light } set {} }   // PokeBar's look is a fixed light one
    override var acceptsFirstResponder: Bool { true }

    /// Index of the settings page showing, or -1 on the home screen.
    var selected: Int { stack.last ?? -1 }
    private var overlayOpen: Bool { pickerOpen || gamesOpen }
    private var atHome: Bool { stack.isEmpty && !overlayOpen }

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

    private var content: FlippedView { stack.isEmpty ? home : tabs[stack.last!].view }

    private var screenHeight: CGFloat { NSScreen.screens.first?.visibleFrame.height ?? 800 }

    /// The scrolling card on home is the System card: it takes what the screen leaves under everything else, at most its own height.
    private var homeContentHeight: CGFloat {
        let above = Theme.pad + HeroView.height + Theme.gap + bannersHeight + QuickSwapView.height + Theme.gap + ControlsView.height + Theme.gap
        let below = Theme.gap + FooterView.height + Theme.pad
        return min(home.frame.height, max(screenHeight - 24 - above - below, 60))
    }
    private var bannersHeight: CGFloat { banners.isEmpty ? 0 : CGFloat(banners.count) * (BannerView.height + Theme.gap) }
    /// Tallest a settings page may be (self-test pages only).
    private var maxContent: CGFloat { min(max(screenHeight - topHeight - 2 * Theme.pad - Theme.gap - 150, 200), 520) }
    private var contentHeight: CGFloat { stack.isEmpty ? homeContentHeight : min(content.frame.height, maxContent) }

    /// Height of the home layout; a page over home keeps it, so opening the buddy list never resizes the popover.
    private var homeHeight: CGFloat {
        Theme.pad + HeroView.height + Theme.gap + bannersHeight + QuickSwapView.height + Theme.gap + ControlsView.height + Theme.gap + homeContentHeight + Theme.gap + FooterView.height + Theme.pad
    }

    #if SELFTEST
    var headerHeightForTest: CGFloat { topHeight }
    var contentHeightForTest: CGFloat { content.frame.height }
    var currentTitle: String { stack.isEmpty ? (pickerOpen ? "Buddies" : gamesOpen ? "Games" : "home") : tabs[stack.last!].title }
    /// All the text on the home screen (header, banners, Quick Swap, controls, System card, footer), joined.
    var homeTextForTest: String { ([hero, quick, controls, footer].compactMap { $0 } + banners).flatMap { Self.texts($0) }.joined(separator: " | ") + " | " + Self.texts(home).joined(separator: " | ") }
    var pickerRowCountForTest: Int { picker?.items.count ?? 0 }
    var pickerTitleForTest: String { picker.map { Self.texts($0).joined(separator: " | ") } ?? "" }
    var sliderCountForTest: Int { sliders.count }
    private static func texts(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts) }
    #endif

    var preferredSize: NSSize {
        let h = stack.isEmpty ? homeHeight : Theme.pad + topHeight + Theme.gap + contentHeight + Theme.pad
        return NSSize(width: 2 * Theme.pad + Self.width, height: h)
    }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        let W = Self.width

        addSubview(contentCard)

        // Who is out, what they are doing, and the buttons.
        let current = app.spritePath.map { URL(fileURLWithPath: $0) }
        let dot = app.statusDot()
        let hero = HeroView(width: W, name: current.map { spriteDisplayName($0.path) } ?? "No buddy yet",
                            status: app.statusText(), statusColor: dot.0, pulsing: dot.1, preview: current.flatMap { previewImage(for: $0) }, on: app.enabled,
                            pinned: app.currentIsPinned)
        hero.onPicker = { [weak self] in self?.setPicker(open: !(self?.pickerOpen ?? false)) }
        hero.onPortraitTap = { [weak self] in   // a sleeping buddy's portrait wakes it; an awake one flips to its Pokédex card (handled by the tile)
            guard let self, self.app.enabled, self.app.walker.asleep else { return }
            self.app.wakeSprite()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refreshLive() }
        }
        hero.setDex(currentDex)
        hero.setSleeping(app.walker.asleep && app.enabled, glow: app.sleepGlow())
        hero.onPin = { [weak self] in
            guard let self, let p = self.app.spritePath else { return }
            let name = spriteDisplayName(p), before = self.app.quickSwaps
            let undo: () -> Void = { [weak self] in self?.app.setQuickSwaps(before); self?.quick.refresh(); self?.hero.setPinned(self?.app.currentIsPinned ?? false) }
            switch self.app.togglePin(p) {
            case .pinned: self.quick.refresh(); self.quick.toast("Pinned \(name)", undo: undo)
            case .unpinned: self.quick.refresh(); self.quick.toast("Removed \(name)", undo: undo)
            case .full: self.quick.toast("Quick Swap is full (6). Remove one first")
            }
            self.hero.setPinned(self.app.currentIsPinned)
        }
        hero.onStatus = app.statusAction()
        addSubview(hero)
        self.hero = hero

        rebuildBanners()

        let q = QuickSwapView(app: app, width: W)   // the saved buddies for one-click swaps
        q.onSwap = { [weak self] path in self?.app.useSprite(path); self?.refreshLive(); self?.picker?.setChecked(path) }
        q.onChanged = { [weak self] in self?.hero.setPinned(self?.app.currentIsPinned ?? false) }
        q.onAdd = { [weak self] in self?.setPicker(open: true, pinHint: true) }
        q.onEdit = { [weak self] path in self?.app.openSettings(); self?.app.settingsWindow?.editBuddy(path) }
        addSubview(q)
        quick = q

        // Controls: Speed (each buddy remembers its own) and the daily pills. Size lives in the studio.
        let c = ControlsView(app: app, width: W) { [weak self] in self?.setGames(open: !(self?.gamesOpen ?? false)) }
        addSubview(c)
        controls = c
        applyHeroAction()

        backBar = BackBarView(width: W) { [weak self] in self?.back() }
        addSubview(backBar)

        addSubview(scroll)
        let built = app.panelPages(width: W) { [weak self] title in self?.push(title) }
        home = built.home
        tabs = built.pages
        stack = stack.filter { tabs.indices.contains($0) }
        system?.onResize = { [weak self] in self?.systemResized() }

        footer = FooterView(width: W, onSettings: { [weak self] in self?.app.openSettings() },
                            onAwake: { [weak self] in self?.app.setStayAwake(!(self?.app.stayAwakeOn ?? false)) },
                            onToggle: { [weak self] in self?.app.setEnabled(!(self?.app.enabled ?? true)); self?.refreshLive() },
                            onQuit: { NSApp.terminate(nil) })
        footer.setEnabled(app.enabled); footer.setStayAwake(app.stayAwakeOn, enabled: !app.stayAwakeUnavailable)
        addSubview(footer)

        picker?.removeFromSuperview()
        let p = BuddyPickerView(app: app, width: W)
        p.onPinChanged = { [weak self] in self?.quick.refresh(); self?.hero.setPinned(self?.app.currentIsPinned ?? false) }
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

    /// Strain and issue banners: slim cards under the header (the same data and actions the old home rows had).
    private func rebuildBanners() {
        banners.forEach { $0.removeFromSuperview() }
        banners = []
        let W = Self.width
        if app.strainActive, let cause = app.strainCause, !dismissedStrain {
            banners.append(BannerView(width: W, symbol: "flame.fill", tint: .systemOrange, text: cause.sentence, actionTitle: cause.canQuit ? "Quit \(cause.name)" : nil,
                                      onAction: cause.canQuit ? { [weak self] in self?.app.afterClosing { self?.app.quitCauseApp() } } : nil,
                                      onClose: { [weak self] in self?.dismissedStrain = true; self?.bannersChanged() }))
        }
        for i in app.issues.prefix(2) {
            banners.append(BannerView(width: W, symbol: i.symbol, tint: .systemRed, text: "\(i.title). \(i.detail)", actionTitle: "Clear",
                                      onAction: { [weak self] in self?.app.dismissIssue(i.id) }, onClose: { [weak self] in self?.app.dismissIssue(i.id) }))
        }
        if app.issues.count > 2 {
            banners.append(BannerView(width: W, symbol: "exclamationmark.circle", tint: .systemRed, text: "\(app.issues.count - 2) more issues", actionTitle: "Clear all",
                                      onAction: { [weak self] in self?.app.clearIssues() }, onClose: { [weak self] in self?.app.clearIssues() }))
        }
        for b in banners { addSubview(b) }
        shownBannerSignature = bannerSignature
    }

    private func bannersChanged() {
        rebuildBanners()
        applyMode(); frame.size = preferredSize; layoutCards(); onSize?(preferredSize)
    }

    /// The System card opened or closed: the popover follows.
    private func systemResized() {
        guard let m = system else { return }
        home.frame.size.height = m.frame.height
        scroll.contentView.scroll(to: .zero)
        applyMode(); frame.size = preferredSize; layoutCards(); onSize?(preferredSize)
    }

    /// Shows the home screen, a page over it, or a settings page of the stack.
    private func applyMode() {
        let home_ = atHome
        for v in [hero, quick, controls, footer] as [NSView?] { v?.isHidden = !home_ }
        banners.forEach { $0.isHidden = !home_ }
        contentCard.isHidden = overlayOpen
        scroll.isHidden = overlayOpen
        backBar.isHidden = home_
        picker?.isHidden = !pickerOpen
        gamesPicker?.isHidden = !gamesOpen
        topHeight = stack.isEmpty ? HeroView.height : BackBarView.height
        if let top = stack.last {
            let parent = stack.count > 1 ? tabs[stack[stack.count - 2]].title : "Home"
            backBar.set(title: tabs[top].title, parent: parent)
        } else if pickerOpen { backBar.set(title: "Buddies", parent: "Home") }
        else if gamesOpen { backBar.set(title: "Games", parent: "Home") }
        scroll.documentView = content
        for r in Self.navRows(home) + tabs.flatMap({ Self.navRows($0.view) }) { r.refresh?() }
        needsLayout = true
        needsDisplay = true
    }

    /// Frames of every card, from the current page state.
    private func layoutCards() {
        let pad = Theme.pad, W = Self.width, gap = Theme.gap
        var y = pad
        if overlayOpen {
            backBar.frame = NSRect(x: pad, y: y, width: W, height: BackBarView.height)
            let top = y + BackBarView.height + gap
            let pageFrame = NSRect(x: pad, y: top, width: W, height: max(frame.height - top - pad, 0))
            picker?.frame = pageFrame
            gamesPicker?.frame = pageFrame
            return
        }
        if stack.isEmpty {
            hero.frame = NSRect(x: pad, y: y, width: W, height: HeroView.height)
            y += HeroView.height + gap
            for b in banners { b.frame = NSRect(x: pad, y: y, width: W, height: BannerView.height); y += BannerView.height + gap }
            quick.frame = NSRect(x: pad, y: y, width: W, height: QuickSwapView.height)
            y += QuickSwapView.height + gap
            controls.frame = NSRect(x: pad, y: y, width: W, height: ControlsView.height)
            y += ControlsView.height + gap
            let h = contentHeight
            contentCard.frame = NSRect(x: pad, y: y, width: W, height: h)
            y += h + gap
            footer.frame = NSRect(x: pad, y: y, width: W, height: FooterView.height)
        } else {
            backBar.frame = NSRect(x: pad, y: y, width: W, height: BackBarView.height)
            y += BackBarView.height + gap
            contentCard.frame = NSRect(x: pad, y: y, width: W, height: contentHeight)
        }
        scroll.frame = contentCard.frame
        if let doc = scroll.documentView { doc.frame.size.width = W; system?.frame.size.width = W }
    }

    private func transition(animated: Bool) {
        applyMode()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        frame.size = preferredSize
        layoutCards()
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {   // a quick fade in
            let t: NSView = overlayOpen ? (pickerOpen ? picker! : gamesPicker!) : (stack.isEmpty ? self : content)
            t.wantsLayer = true
            t.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.18; t.animator().alphaValue = 1 }
        }
        onSize?(preferredSize)
    }

    /// Slides a page in from the right over the home content (the column keeps its width and height).
    private func slideIn(_ v: NSView?) {
        guard let v, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        v.wantsLayer = true
        guard let l = v.layer else { return }
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = l.position.x + Self.width; a.toValue = l.position.x; a.duration = 0.2
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.add(a, forKey: "slide")
        let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 0; f.toValue = 1; f.duration = 0.2
        l.add(f, forKey: "fade")
    }

    /// Opens or closes the buddy list page. `pinHint` shows "Tap the star on a buddy to pin it here" (from an empty Quick Swap cell).
    func setPicker(open: Bool, pinHint: Bool = false) {
        if open == pickerOpen, !open || !pinHint { return }
        if open { gamesOpen = false }
        pickerOpen = open
        picker?.showPinHint(open && pinHint)
        applyMode(); frame.size = preferredSize; layoutCards(); needsDisplay = true
        onSize?(preferredSize)
        if open {
            slideIn(picker)
            picker?.revealCurrent()   // the buddy in use is in view
            picker?.focusSearch()   // typing searches at once
        } else { window?.makeFirstResponder(nil) }
    }

    /// Opens or closes the games page (the buddy list closes).
    func setGames(open: Bool) {
        guard open != gamesOpen else { return }
        if open { pickerOpen = false }
        gamesOpen = open
        applyMode(); frame.size = preferredSize; layoutCards(); needsDisplay = true
        onSize?(preferredSize)
        if open { slideIn(gamesPicker); window?.makeFirstResponder(nil) }
    }

    /// Moves the pokéball marker in the picker to the buddy that was just picked.
    func pickMarksChanged(to path: String?) { picker?.setChecked(path) }

    /// Slides a settings page in by title (self-test pages).
    func push(_ title: String, animated: Bool = true) {
        guard let i = tabs.firstIndex(where: { $0.title == title }), stack.last != i else { return }
        pickerOpen = false; gamesOpen = false
        stack.append(i)
        transition(animated: animated)
    }

    /// Back: from a page over home to home, else from a settings page to the one below.
    func back(animated: Bool = true) {
        if overlayOpen { pickerOpen = false; gamesOpen = false; picker?.showPinHint(false); transition(animated: animated); window?.makeFirstResponder(nil); return }
        guard !stack.isEmpty else { return }
        stack.removeLast()
        transition(animated: animated)
    }

    /// Jumps straight to a settings page (index in `tabs`), with Back leading home; -1 = home. Used by the self-test renders.
    func select(_ i: Int, animated: Bool = true) {
        pickerOpen = false; gamesOpen = false
        stack = tabs.indices.contains(i) ? [i] : []
        transition(animated: animated)
    }

    private var currentDex: PokedexEntry? { app.spritePath.flatMap { Pokedex.entry(forSpriteNamed: spriteDisplayName($0)) } }

    private func applyHeroAction() {
        if let a = app.heroAction() { hero?.setAction(symbol: a.symbol, label: a.label, tint: a.tint, pill: a.pill, onTap: a.run) }
        else { hero?.setAction(symbol: nil, label: "", tint: .clear, onTap: {}) }
    }

    func toast(_ text: String) { quick?.toast(text) }

    func refreshLive() {
        let d = app.statusDot()
        hero?.setStatus(app.statusText(), color: d.0, pulsing: d.1)
        hero?.setOn(app.enabled)
        hero?.setPinned(app.currentIsPinned)
        hero?.onStatus = app.statusAction()
        hero?.setPicture(app.currentFace())
        hero?.setDex(currentDex)
        hero?.setSleeping(app.walker.asleep && app.enabled, glow: app.sleepGlow())
        quick?.refresh()
        controls?.refresh()
        footer?.setEnabled(app.enabled); footer?.setStayAwake(app.stayAwakeOn, enabled: !app.stayAwakeUnavailable)
        applyHeroAction()
        if bannerSignature != shownBannerSignature { bannersChanged() }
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

    /// Cmd-1…6 swap to that Quick Swap cell, Cmd-, opens Settings, Cmd-Q quits, Cmd-[ goes back.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let c = event.charactersIgnoringModifiers {
            if atHome, let n = Int(c), (1...6).contains(n), quick.swapToSlot(n - 1) { return true }
            if c == "," { app.openSettings(); return true }
            if c == "q" { NSApp.terminate(nil); return true }
            if c == "[", !atHome { back(); return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Esc goes back from a page; on the home screen the popover's own Esc closes it.
    override func cancelOperation(_ sender: Any?) { if atHome { app.panel.close() } else { back() } }
}
