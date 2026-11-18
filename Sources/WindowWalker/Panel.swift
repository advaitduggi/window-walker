import AppKit

/// The settings surface: a popover under the pokéball (it replaced the old nested NSMenu). A fixed header, always in view
/// (who is out and what it is doing with the one big switch, the Speed and Size sliders, quick toggles for Focus / Nap / Roam)
/// and four tabs underneath: Buddy (pick, adjust, wardrobe), Reactions, Time (focus, bedtime, calendar) and More. Everything is
/// built when it opens and freed when it closes, so it costs nothing while closed.
final class PanelController: NSObject, NSPopoverDelegate {
    private unowned let app: AppDelegate
    private var popover: NSPopover?
    private(set) var view: PanelView?
    var isShown: Bool { popover?.isShown == true }

    init(app: AppDelegate) { self.app = app }

    func toggle() { isShown ? close() : show() }

    func show() {
        guard !isShown, let button = app.statusItem.button else { return }
        app.panelWillOpen()
        let v = PanelView(app: app)
        let vc = NSViewController()
        vc.view = v
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient          // a click outside or Esc closes it; switches and sliders never do
        p.animates = true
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
        popover?.contentViewController = nil
        popover = nil
        view = nil
        app.panelDidClose()
    }

    /// Rebuilds the open panel in place (same tab and scroll position) after something changed that many rows depend on.
    func reload() { view?.reload() }
    /// Cheap live refresh (status line, quick toggles) for state that changes while the panel is open.
    func refreshLive() { view?.refreshLive() }
}

final class PanelView: NSView {
    static let width: CGFloat = 360
    private unowned let app: AppDelegate
    private var hero: HeroView!
    private var chips: [(button: ChipButton, isOn: () -> Bool)] = []
    private var tabBar = NSSegmentedControl()
    private let scroll = NSScrollView()
    private(set) var tabs: [(title: String, view: FlippedView)] = []
    private(set) var selected = 0
    private var headerHeight: CGFloat = 0
    var onSize: ((NSSize) -> Void)?

    override var isFlipped: Bool { true }

    init(app: AppDelegate, selected: Int = 0) {
        self.app = app
        self.selected = selected
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400))
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false   // the popover's own translucent backdrop shows through
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        build()
        frame.size = preferredSize
    }

    required init?(coder: NSCoder) { fatalError() }

    /// All the switch rows in every tab (the self-test clicks them by title).
    var switchRows: [SwitchRowView] { tabs.flatMap { Self.collect($0.view) } }
    private static func collect(_ v: NSView) -> [SwitchRowView] { (v as? SwitchRowView).map { [$0] } ?? v.subviews.flatMap(collect) }

    private var maxContent: CGFloat {
        let screen = (NSScreen.screens.first?.visibleFrame.height ?? 800)
        return min(max(screen - headerHeight - 150, 200), 380)
    }

    #if SELFTEST
    var headerHeightForTest: CGFloat { headerHeight }
    #endif

    var preferredSize: NSSize {
        NSSize(width: Self.width, height: headerHeight + min(tabs[selected].view.frame.height, maxContent))
    }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        chips = []
        let W = Self.width
        var y: CGFloat = 4

        // Who is out, what they are doing, and the one big switch.
        let current = app.spritePath.map { URL(fileURLWithPath: $0) }
        let dot = app.statusDot()
        let hero = HeroView(width: W, name: current.map { spriteDisplayName($0.path) } ?? "No sprite yet",
                            status: app.statusText(), statusColor: dot.0, pulsing: dot.1, preview: current.flatMap { previewImage(for: $0) }, on: app.enabled)
        hero.onToggle = { [weak self] on in self?.app.setEnabled(on); self?.refreshLive() }
        hero.frame.origin = NSPoint(x: 0, y: y)
        addSubview(hero)
        self.hero = hero
        y += hero.frame.height

        // The two sliders used every day (each buddy remembers its own).
        for row in [
            SliderRowView(title: "Speed", low: "tortoise.fill", high: "hare.fill", range: speedRange, value: Double(app.walker.speed), width: W,
                          format: { Words.speed($0) }) { [weak app] v in app?.setSpeed(v) },
            SliderRowView(title: "Size", low: "textformat.size.smaller", high: "textformat.size.larger", range: sizeRange, value: Double(spriteHeight), width: W,
                          format: { Words.size($0) }) { [weak app] v in app?.setSize(v) },
        ] {
            row.frame.origin = NSPoint(x: 0, y: y)
            addSubview(row)
            y += row.frame.height
        }

        // Quick toggles: the things you flip on and off through the day.
        let quick: [(String, String, () -> Bool, () -> Void)] = [
            ("Focus", "timer", { [weak app] in (app?.focusPhase ?? .idle) != .idle }, { [weak app] in
                guard let app else { return }
                if app.focusPhase == .idle { app.startFocus() } else { app.stopFocus() }
                app.panel.reload() }),
            ("Nap", "moon.zzz.fill", { [weak app] in app?.walker.asleep ?? false }, { [weak app] in
                guard let app else { return }
                if app.walker.asleep { app.wakeSprite() } else { app.takeNap() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { app.panel.reload() } }),
            ("Roam", "figure.walk", { [weak app] in app?.walker.wander ?? false }, { [weak app] in
                guard let app else { return }
                app.setWander(!app.walker.wander)
                app.panel.reload() }),
            ("Games", "gamecontroller", { false }, { [weak app] in app?.showGamesMenu() }),
        ]
        var x: CGFloat = 16
        for (title, symbol, isOn, tap) in quick {
            let chip = ChipButton(title: title, symbol: symbol, on: isOn(), onTap: tap)
            chip.frame.origin = NSPoint(x: x, y: y + 6)
            addSubview(chip)
            chips.append((chip, isOn))
            x += chip.frame.width + 8
        }
        y += 40

        // The tabs.
        tabBar = NSSegmentedControl(labels: ["Buddy", "Reactions", "Time", "More"], trackingMode: .selectOne, target: self, action: #selector(tabChanged(_:)))
        tabBar.frame = NSRect(x: 16, y: y, width: W - 32, height: 26)
        tabBar.segmentDistribution = .fillEqually
        tabBar.setAccessibilityLabel("Settings section")
        addSubview(tabBar)
        y += 36
        headerHeight = y

        addSubview(scroll)
        tabs = app.panelTabs(width: W)
        selected = min(selected, tabs.count - 1)
        tabBar.selectedSegment = selected
        scroll.documentView = tabs[selected].view
    }

    /// Rebuilds everything in place, keeping the tab and the scroll position.
    func reload() {
        let offset = scroll.contentView.bounds.origin.y
        build()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scroll.reflectScrolledClipView(scroll.contentView)
        onSize?(preferredSize)
        needsLayout = true
    }

    func refreshLive() {
        let d = app.statusDot()
        hero?.setStatus(app.statusText(), color: d.0, pulsing: d.1)
        hero?.setOn(app.enabled)
        for c in chips { c.button.isOn = c.isOn() }
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) { select(sender.selectedSegment) }

    func select(_ i: Int, animated: Bool = true) {
        guard tabs.indices.contains(i) else { return }
        selected = i
        tabBar.selectedSegment = i
        let t = tabs[i].view
        scroll.documentView = t
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        if animated {   // a quick fade in while the popover glides to the new height
            t.wantsLayer = true
            t.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.2; t.animator().alphaValue = 1 }
        }
        onSize?(preferredSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scroll.frame = NSRect(x: 0, y: headerHeight, width: bounds.width, height: max(0, bounds.height - headerHeight))
        if let doc = scroll.documentView { doc.frame.size.width = bounds.width }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: headerHeight - 1, width: bounds.width, height: 0.5).fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
