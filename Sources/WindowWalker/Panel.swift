import AppKit

/// The settings surface: a popover under the pokéball (it replaced the old nested NSMenu). It opens on a short home screen (who is
/// out and what it is doing with the one big switch, the Speed and Size sliders, and one big row per topic); tapping a row slides
/// in that page under a Back bar (see `PanelTabs.swift` for the pages). Everything is built when it opens and freed when it closes,
/// so it costs nothing while closed.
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
    private var sliders: [SliderRowView] = []
    private var backBar: BackBarView!
    private let scroll = NSScrollView()
    private var home: FlippedView!
    private(set) var tabs: [(title: String, view: FlippedView)] = []   // every page (the home screen is separate)
    private var stack: [Int] = []          // pages slid in on top of home, last = the one showing; empty = home
    private var homeHeaderHeight: CGFloat = 0
    private var headerHeight: CGFloat = 0
    var onSize: ((NSSize) -> Void)?

    override var isFlipped: Bool { true }

    /// Index of the page showing, or -1 on the home screen.
    var selected: Int { stack.last ?? -1 }
    private var atHome: Bool { stack.isEmpty }

    init(app: AppDelegate) {
        self.app = app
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

    /// All the switch rows on every page (the self-test clicks them by title).
    var switchRows: [SwitchRowView] { tabs.flatMap { Self.collect($0.view) } }
    private static func collect(_ v: NSView) -> [SwitchRowView] { (v as? SwitchRowView).map { [$0] } ?? v.subviews.flatMap(collect) }
    private static func navRows(_ v: NSView) -> [NavRowView] { (v as? NavRowView).map { [$0] } ?? v.subviews.flatMap(navRows) }

    private var maxContent: CGFloat {
        let screen = (NSScreen.screens.first?.visibleFrame.height ?? 800)
        return min(max(screen - headerHeight - 150, 200), 460)
    }

    private var content: FlippedView { atHome ? home : tabs[stack.last!].view }

    #if SELFTEST
    var headerHeightForTest: CGFloat { headerHeight }
    var contentHeightForTest: CGFloat { content.frame.height }
    var currentTitle: String { atHome ? "home" : tabs[stack.last!].title }
    #endif

    var preferredSize: NSSize {
        NSSize(width: Self.width, height: headerHeight + min(content.frame.height, maxContent))
    }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        sliders = []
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
            sliders.append(row)
            y += row.frame.height
        }
        homeHeaderHeight = y + 6

        backBar = BackBarView(width: W) { [weak self] in self?.back() }
        backBar.frame.origin = NSPoint(x: 0, y: 0)
        addSubview(backBar)

        addSubview(scroll)
        let built = app.panelPages(width: W) { [weak self] title in self?.push(title) }
        home = built.home
        tabs = built.pages
        stack = stack.filter { tabs.indices.contains($0) }
        applyMode()
    }

    /// Shows the home screen or the top page of the stack: header, scroll content, Back bar.
    private func applyMode() {
        hero.isHidden = !atHome
        sliders.forEach { $0.isHidden = !atHome }
        backBar.isHidden = atHome
        headerHeight = atHome ? homeHeaderHeight : BackBarView.height
        if let top = stack.last {
            let parent = stack.count > 1 ? tabs[stack[stack.count - 2]].title : "Home"
            backBar.set(title: tabs[top].title, parent: parent)
        }
        scroll.documentView = content
        for r in Self.navRows(home) + tabs.flatMap({ Self.navRows($0.view) }) { r.refresh?() }
        needsLayout = true
        needsDisplay = true
    }

    private func transition(animated: Bool) {
        applyMode()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        if animated {   // a quick fade in while the popover glides to the new height
            let t = content
            t.wantsLayer = true
            t.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.2; t.animator().alphaValue = 1 }
        }
        onSize?(preferredSize)
    }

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

    func refreshLive() {
        let d = app.statusDot()
        hero?.setStatus(app.statusText(), color: d.0, pulsing: d.1)
        hero?.setOn(app.enabled)
        for r in Self.navRows(home) + tabs.flatMap({ Self.navRows($0.view) }) { r.refresh?() }
    }

    /// Rebuilds everything in place, keeping the page and the scroll position.
    func reload() {
        let offset = scroll.contentView.bounds.origin.y
        build()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scroll.reflectScrolledClipView(scroll.contentView)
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

    /// Esc on a page goes back (on the home screen the popover's own Esc closes it).
    override func cancelOperation(_ sender: Any?) { if atHome { app.panel.close() } else { back() } }
}
