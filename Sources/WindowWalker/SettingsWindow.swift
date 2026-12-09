import AppKit

/// The full settings window: a page list on the left, the page in the middle and, on the right, a stage that shows the buddy the way
/// the old Pokémon games showed a summoned Pokémon (a grass platform, a flash of light). The stage plays any of the buddy's animations
/// (walk, idle, sleep, cheer, sad, pain, work, dance) so a change in the settings can be judged by eye. The popover keeps the quick
/// settings; this window is for everything else. It is built when opened and freed when closed.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private unowned let app: AppDelegate
    private var window: NSWindow?
    private var root: SettingsRoot?
    var isOpen: Bool { window != nil }
    /// The tray opens on its own: a settings window left open is put away (not closed, nothing is lost) and comes back with All Settings.
    func tuckAway() { window?.orderOut(nil) }

    init(app: AppDelegate) { self.app = app }

    func show(page: String? = nil) {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); if let page { root?.select(page) }; return }
        let r = SettingsRoot(app: app)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: r.frame.size), styleMask: [.titled, .closable, .fullSizeContentView],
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
        window = nil; root = nil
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
    /// Opens the studio on another buddy (a quick-swap slot's edit button) without putting it on the bar.
    func editBuddy(_ path: String) { show(page: nil); root?.stage.showBuddy(path) }
    /// Many rows depend on a change: rebuild the page showing.
    func rebuildPage() { root?.rebuild() }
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
    override var isFlipped: Bool { true }
    override var appearance: NSAppearance? { get { Theme.light } set {} }

    init(app: AppDelegate) {
        self.app = app
        stage = StageView(app: app, frame: NSRect(x: 0, y: 0, width: Self.stageW, height: 560))
        let pad = Theme.pad
        super.init(frame: NSRect(x: 0, y: 0, width: Self.sideW + Self.pageW + Self.stageW + 2 * pad + 2 * Theme.gap + 24, height: 576))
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
        buildSide()
        rebuild()
        layoutAll()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Sidebar: fixed section captions, then entries. `sub` entries belong to the Reactions disclosure; "More" is shown as "Settings".
    private static let order: [(title: String, symbol: String?, kind: String)] = [
        ("BUDDY", nil, "label"), ("Looks", "figure.walk", ""), ("Wardrobe", "tshirt", ""),
        ("REACTIONS", nil, "label"), ("Reactions", "bolt", "disclosure"),
        ("Developer", "terminal", "sub"), ("Media", "music.note", "sub"), ("Mac health", "heart.text.square", "sub"),
        ("Plug & files", "externaldrive", "sub"), ("Daily life", "sun.max.fill", "sub"),
        ("ROUTINES", nil, "label"), ("Time", "clock", ""), ("Games", "gamecontroller", ""),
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
        var y = pad + 14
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

/// The preview stage, in the look of the old handheld battle screen: a striped sunset sky, a grass platform with the buddy on it, a name
/// compass and a dialogue box ("A wild RAYQUAZA appeared!"). It is its own little world, apart from the buddy on the
/// bar: it can browse any Pokémon, every chip plays that animation straight from its own file (Hop is the pack's hop, Sleep its sleep),
/// the turn buttons pick an angle and the speed chips a speed for each animation. Nothing reaches the menu bar until **Save to menu bar**:
/// then the Pokémon shown, the walking angle and the animation speeds go to the real buddy.
final class StageView: NSView {
    private unowned let app: AppDelegate
    private var path: String?                 // the Pokémon being previewed (its walk file)
    private var facing = 7                    // 7 = the 3/4 view looking at you (down-left), 0 front, ... (SpriteCollab's rows)
    private var facingChanged = false
    private var speeds: [String: Double] = [:]   // draft speed per animation key (a mood's name, or "x:<Extra>")
    private var key = "walk"                  // the animation showing
    private let arena = CALayer()
    private let spriteLayer = CALayer()
    private let flash = CALayer()
    private let compass = PixelCompass()   // top left: which way the buddy's art faces
    private let dialogue = DialogueView()
    // Two tabs under the stage: the character (animation, angle, speed, reactions) and the speech bubble (kind and where it sits).
    private var tab = 0
    private let tabChips: [PixelTab]
    private let strip = FilmStripView(frame: .zero)   // the film strip of this Pokémon's own animations
    private let bubbleReset = PixelButton(title: "RESET POSITION")
    private let speedSteps = PixelSteps(label: "SPEED", values: [0.25, 0.5, 1, 2], names: ["¼×", "½×", "1×", "2×"])   // top right of the stage
    private let bubbleLayer = CALayer()      // the speech bubble preview, dragged to where it should sit on the bar
    private var bubbleDX: CGFloat = 0, bubbleDY: CGFloat = 0
    private var bubbleChanged = false
    private var bubbleFlip = false
    private var symbol = "exclaim"          // the symbol the preview bubble shows (preview only; the bar picks its own by what happens)
    private let symStrip = FilmStripView(frame: .zero)
    private let symPrev = PixelArrow(pointsRight: false), symNext = PixelArrow(pointsRight: true)
    private let flipChip = PixelButton(title: "FLIP")
    #if SELFTEST
    private var testView: NSView?
    #endif
    private var barEdge: CALayer?
    private var bubbleScale: CGFloat = 1
    private let scaleSlider = NSSlider(value: 1, minValue: bubbleScaleRange.lowerBound, maxValue: bubbleScaleRange.upperBound, target: nil, action: nil)
    private let animPrev = PixelArrow(pointsRight: false), animNext = PixelArrow(pointsRight: true)   // Bubble tab: which animation sits behind the bubble
    private let allChip = PixelButton(title: "ALL")   // Bubble tab: "All animations" scope switch
    private let bubbleState = NSTextField(labelWithString: "Default")
    private var bubbleAll: Bool = (UserDefaults.standard.object(forKey: "bubbleAll") as? Bool) ?? true
    private let scaleLabel = NSTextField(labelWithString: "Bubble size")
    private let scaleValue = NSTextField(labelWithString: "1.0×")
    private var scaleChanged = false
    override var mouseDownCanMoveWindow: Bool { false }   // the window drags by its background: a drag on the picture moves the bubble instead
    private var dragging = false
    private static let bubbleK: CGFloat = 3.3   // stage points per menu bar point: the sprite, the bubble and the canvas all use this one scale
    // The menu bar canvas: the strip of the screen the buddy's window shows, drawn to the same scale as everything in it (and clipping like it).
    private let canvas = CALayer()
    private var frameLine = CAShapeLayer(), barTag = CATextLayer()
    private var showBar = UserDefaults.standard.object(forKey: "previewBar") as? Bool ?? true   // the canvas guide can be switched off to see the buddy unframed
    private let barToggle = PixelToggle(label: "TOGGLE WINDOW")   // icon only: shows or hides the window guide
    private let sizeBar = PixelSlider(label: "SIZE", range: sizeRange)   // vertical, on the right of the stage; its label also carries the overlap readout
    private let stripPrev = PixelArrow(pointsRight: false)
    private let stripNext = PixelArrow(pointsRight: true)
    private var barPt: CGFloat { CGFloat(LookSolver.barPt) }   // window bottom to screen top
    private var sizePt: CGFloat = 48, offsetPt: CGFloat = 0
    private var sizeChanged = false, offsetChanged = false
    private var shiftFrac: Double = 0, shiftChanged = false   // sideways shift of the picture, as a fraction of its width
    private let moveButton = PixelButton(title: "MOVE")
    private var moveMode = false
    private var moveDrag: (p: CGPoint, off: CGFloat, shift: Double)?
    private var curPicture: Sprite?
    // Every variation (animation) has its own size, height and bubble: edits belong to the one showing and are kept per variation.
    private struct Look { var size: Double, offset: Double, bx: Double, by: Double, bs: Double, face: Int, flip: Bool = false, dx: Double = 0 }
    private var looks: [String: Look] = [:]        // saved looks of this buddy's variations, plus the ones edited and not yet saved
    private var faceEdited: Set<String> = []      // variations whose direction was turned (only those change the bar's walking angle)
    private var dirtyLooks: Set<String> = []       // variations edited since the last Save
    // Group editing: the animations ticked on their tiles are edited together. A change to the one showing (size as a ratio, height / sideways
    // place / bubble as a shift, speed as a ratio, bubble flip) is carried over to every other member, so the whole set moves as one.
    private var groupKeys: Set<String> = [] { didSet { refreshGroupChip(); strip.setGroup(groupKeys); refreshSyncButton() } }   // the selection: edits apply to all of it
    // Events pane: which animation this Pokémon plays for each moment. Edited as a draft; Save stores it.
    private let eventsPanel = EventsPanel()
    private var eventDraft: [String: String] = [:]
    private var thumbs: [String: CGImage] = [:]
    private var syncBase: Look?, syncSpeed: Double = 1
    private let groupChip = PixelButton(title: "GROUP ALL")
    private var anyEdit: Bool { sizeChanged || offsetChanged || shiftChanged || bubbleChanged || scaleChanged || facingChanged }
    private var draftLook: Look { Look(size: Double(sizePt), offset: Double(offsetPt), bx: Double(bubbleDX), by: Double(bubbleDY), bs: Double(bubbleScale), face: facing, flip: bubbleFlip, dx: shiftFrac) }
    /// What a variation without a look of its own starts from: the buddy's saved size and height and the bar's bubble.
    private var baseLook: Look { baseLook(for: key) }
    private func baseLook(for k: String) -> Look {
        var size = Double(defaultSize), offset = 0.0
        if let path, path == app.spritePath { size = Double(spriteHeight); offset = Double(spriteOffset) }
        else if let st = app.storedSettings(for: path) { size = st.size; offset = st.offset }
        return Look(size: size, offset: offset, bx: Double(app.walker.bubbleDX), by: Double(app.walker.bubbleDY), bs: Double(app.walker.bubbleScale), face: k == "walk" ? app.walkRow(for: path) : app.startRow(path, k), flip: app.walker.bubbleFlip, dx: 0)   // what the bar shows: the walk's own facing, side view for a variation with no saved direction
    }
    private func applyLook(_ l: Look) {
        sizePt = CGFloat(l.size); offsetPt = CGFloat(l.offset); bubbleDX = CGFloat(l.bx); bubbleDY = CGFloat(l.by); bubbleScale = CGFloat(l.bs)
        facing = l.face; bubbleFlip = l.flip; shiftFrac = l.dx; shiftChanged = false; applyBubbleLook()
        syncBase = l; syncSpeed = speeds[key] ?? 1   // the group's reference: loading a look is not an edit
        facingChanged = false; sizeChanged = false; offsetChanged = false; bubbleChanged = false; scaleChanged = false
        refreshSave()
        sizeBar.value = l.size; offsetBar.value = l.offset; offsetBar.typeRange = key == "walk" ? nil : variantOffsetRange
        scaleSlider.doubleValue = l.bs; scaleValue.stringValue = String(format: "%.1f×", l.bs)
    }
    /// Moving to another variation: what was edited stays with the one it was edited on, the new one brings its own values.
    /// Which animations an edit reaches. The Bubble tab has its own scope (`bubbleAll`) and ignores the Buddy tab's selection, which comes back unchanged.
    private var editScope: Set<String> { tab == 1 ? (bubbleAll ? Set(strip.keys.filter { has($0) }).union([key]) : [key]) : groupKeys }
    private func groupSync() {
        guard let b = syncBase else { syncBase = draftLook; syncSpeed = speeds[key] ?? 1; return }
        let d = draftLook, sp = speeds[key] ?? 1
        defer { syncBase = d; syncSpeed = sp }
        let scope = editScope, bubbleOnly = tab == 1
        guard scope.count > 1, scope.contains(key) else { return }
        let changed = bubbleOnly ? (d.bx != b.bx || d.by != b.by || d.bs != b.bs || d.flip != b.flip) : d.size != b.size || d.offset != b.offset || d.dx != b.dx || d.bx != b.bx || d.by != b.by || d.bs != b.bs || d.flip != b.flip || sp != syncSpeed
        guard changed else { return }
        for k in scope where k != key && has(k) {
            var l = looks[k] ?? baseLook(for: k)
            if !bubbleOnly {
                if d.size != b.size, b.size > 0 { l.size = min(max(l.size * d.size / b.size, sizeRange.lowerBound), sizeRange.upperBound) }
                l.offset = min(max(l.offset + (d.offset - b.offset), variantOffsetRange.lowerBound), variantOffsetRange.upperBound)
                l.dx = min(max(l.dx + (d.dx - b.dx), -0.6), 0.6)
            }
            l.bx += d.bx - b.bx; l.by += d.by - b.by
            if d.bs != b.bs, b.bs > 0 { l.bs = min(max(l.bs * d.bs / b.bs, bubbleScaleRange.lowerBound), bubbleScaleRange.upperBound) }
            if d.flip != b.flip { l.flip = d.flip }
            looks[k] = l; dirtyLooks.insert(k)
            if !bubbleOnly { customStaged.insert(k); autoStaged.remove(k) }
            if !bubbleOnly, sp != syncSpeed, syncSpeed > 0 { speeds[k] = min(max((speeds[k] ?? 1) * sp / syncSpeed, 0.1), 4) }
        }
        placeGhosts()
    }

    // MARK: Selection (Finder style): click selects one, Cmd-click toggles, Shift-click selects a range, Cmd-A selects all. Edits apply to the whole selection.

    private func selectAnimation(_ k: String, _ mods: NSEvent.ModifierFlags) {
        window?.makeFirstResponder(self)
        let order = strip.keys
        if mods.contains(.command) {
            var g = groupKeys.isEmpty ? Set([key]) : groupKeys
            if g.contains(k), g.count > 1 {
                g.remove(k); groupKeys = g
                if k == key, let n = order.first(where: { g.contains($0) }) { show(n, message: nil) }
                syncBase = draftLook; syncSpeed = speeds[key] ?? 1
            } else { g.insert(k); groupKeys = g; selAnchor = k; show(k, message: nil) }
        } else if mods.contains(.shift), let a = order.firstIndex(of: selAnchor ?? key), let b = order.firstIndex(of: k) {
            groupKeys = Set(order[min(a, b)...max(a, b)]); show(k, message: nil)
        } else { groupKeys = []; selAnchor = k; pick(k) }
        syncBase = draftLook; syncSpeed = speeds[key] ?? 1
        if groupKeys.count > 1 { say("Editing \(groupKeys.count) animations: size, height, place, bubble and speed changes go to all of them.") }
        refreshSave()
    }
    private func selectAll() {
        let all = Set(strip.keys)
        guard all.count > 1 else { note("Only one animation to edit."); return }
        groupKeys = all; syncBase = draftLook; syncSpeed = speeds[key] ?? 1
        say("Editing all \(all.count) animations.")
        refreshSave()
    }
    private func clearSelection() {
        guard groupKeys.count > 1 else { return }
        groupKeys = []; selAnchor = key; syncBase = draftLook; syncSpeed = speeds[key] ?? 1
        say("Editing \(Self.moodNames[key] ?? key) only."); refreshSave()
    }
    /// The animations an action applies to: the selection, or the one showing.
    private var selectedKeys: Set<String> { groupKeys.count > 1 ? groupKeys : [key] }

    private func switchLook(to k: String) {
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key); if facingChanged { faceEdited.insert(key) } }
        applyLook(looks[k] ?? baseLook(for: k))
    }
    private let offsetBar = PixelSlider(label: "HEIGHT", range: offsetRange, tint: NSColor(srgbRed: 0.10, green: 0.62, blue: 0.68, alpha: 1))   // vertical, on the left
    private var fitInfo: (frameW: CGFloat, frameH: CGFloat, walkH: CGFloat, ratio: CGFloat) = (1, 1, 1, 1)
    private var dragStart: (p: CGPoint, dx: CGFloat, dy: CGFloat)?
    // The turntable: a ring on the platform's rim with one knob. Drag the knob round the ring; it snaps to each direction the animation really
    // has art for and clicks the trackpad at every stop. The back half of the ring runs behind the buddy, so it can be turned without a handle in the way.
    private let dialLayer = CALayer()
    private let dialKnob = CALayer()
    static let diskFrac: CGFloat = 0.54   // the platform / menu bar canvas width as a share of the stage (leaves the right margin for the metrics)
    private var dialTrack: CAShapeLayer?
    private var dialBar: CALayer?
    static func dialBarColor(bright: Bool) -> CGColor { (bright ? ToggleControl.ballRed.blended(withFraction: 0.08, of: .white) ?? ToggleControl.ballRed : ToggleControl.ballRed).cgColor }
    static func dialScale(_ v: CGFloat) -> CATransform3D { CATransform3DMakeScale(v, v, 1) }
    /// One of eight pixel chevrons (6 x 9 pt in the pointing direction, cream with an ink outline), drawn pre-rotated into a small bitmap, no antialiasing.
    static func chevronImage(_ dir: Int) -> CGImage? {
        let px = 18, ink = CGColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), cream = CGColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setShouldAntialias(false); ctx.setLineCap(.square); ctx.setLineJoin(.miter)
        ctx.translateBy(x: CGFloat(px) / 2, y: CGFloat(px) / 2); ctx.rotate(by: -CGFloat(dir) * .pi / 4)   // screen angles run down, the bitmap's up
        let path = CGMutablePath(); path.move(to: CGPoint(x: -4, y: 8)); path.addLine(to: CGPoint(x: 4, y: 0)); path.addLine(to: CGPoint(x: -4, y: -8))
        ctx.addPath(path); ctx.setStrokeColor(ink); ctx.setLineWidth(6); ctx.strokePath()
        ctx.addPath(path); ctx.setStrokeColor(cream); ctx.setLineWidth(3); ctx.strokePath()
        return ctx.makeImage()
    }
    private var dialTicks: [Int: CALayer] = [:]
    private var dialChevrons: [(layer: CALayer, out: CGPoint)] = []
    private var dialCaptions: [CATextLayer] = []
    private let dialChip = CALayer(), dialChipText = CATextLayer()
    private var dialFocused = false, ringHover = false, handleHover = false
    private let dialAX = DialAXElement()
    private var dialLearned: Bool { stored(UserDefaults.standard.object(forKey: "dialLearned"), 0...1, 0) >= 1 }
    // The size metrics in the right margin
    private struct GuideInfo { var headY: Double, lowY: Double, gap: Double, overlap: Double, height: Double, gapWarn: Bool, sinkWarn: Bool }
    private var guideInfo: GuideInfo?
    private let guideLayer = CALayer()
        private var lastGuideSig: [CGFloat]?
    private var dialAvail: Set<Int> = [2]
    private var dialDragging = false
    /// A pixel arrow pointing right (symmetric top to bottom); the knob turns it to point outward from the platform.
    private static let arrowKnob: CGImage? = {
        let rows = ["......kk....", "......krk...", "kkkkkkkrrk..", "krrrrrrrrrk.", "krrrrrrrrrrk", "krrrrrrrrrk.", "kkkkkkkrrk..", "......krk...", "......kk...."]
        guard let ctx = CGContext(data: nil, width: 12, height: 9, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (y, row) in rows.enumerated() { for (x, ch) in row.enumerated() where ch != "." {
            if ch == "k" { ctx.setFillColor(red: 0.16, green: 0.10, blue: 0.14, alpha: 1) } else { ctx.setFillColor(red: 0.94, green: 0.20, blue: 0.22, alpha: 1) }
            ctx.fill(CGRect(x: x, y: 8 - y, width: 1, height: 1)) } }
        return ctx.makeImage()
    }()
    private let prevBuddy = PixelArrow(pointsRight: false)
    private let nextBuddy = PixelArrow(pointsRight: true)
    private let nameLabel = PixelPlate()
    private let saveButton = PixelButton(title: "SAVE TO MENU BAR")   // drawn as a floppy disk, with an orange dot while something is unsaved
    private let syncButton = PixelButton(title: "SYNC SMART SETTINGS")   // drawn as the two rotating arrows
    // Frame editor ("EDIT SPRITE FRAMES"): the pictures of one animation as a timeline, to delete, duplicate and choose where it starts and stops.
    private let undoButton = PixelButton(title: "UNDO")
    private let redoButton = PixelButton(title: "REDO")
    private struct FrameSnap { var seq: [Int], adj: [[Double]], start: Int, end: Int, sel: Int }
    private var undoStack: [FrameSnap] = [], redoStack: [FrameSnap] = []
    private let dupButton = PixelButton(title: "COPY")      // icons: see init
    private let delButton = PixelButton(title: "DELETE")
    private let pictureReadout = NSTextField(labelWithString: ""), playsReadout = NSTextField(labelWithString: "")
    private let scaleChip = ScaleChip()        // "120%" or "120% moved": click resets the picture
    private var edHandles: [CALayer] = []      // the four corner squares that scale the picture
    private var scaleDrag: (anchor: CGPoint, d0: CGFloat, s0: Double)?
    private var dragPushed = false             // one undo step per drag, taken on the first movement
    private let frameStrip = FilmStripView(frame: .zero)
    private var editing = false
    private var edSeq: [Int] = [], edStart = 0, edEnd = 0, edSel = 0
    private var edAdj: [[Double]] = []          // per position: scale, dx, dy (see FrameEdit)
    private let playButton = PixelButton(title: "PLAY")
    private let resetFrameButton = PixelButton(title: "RESET")
    private var playing = false
    private var rangeFresh = false
    // Edit priority (bubble tab): the reaction types as a stack to drag into the order the bar should favour.
    private let priorityButton = PixelButton(title: "EDIT PRIORITY")
    private let priStack = PriorityStack(frame: .zero)
    private let priReset = PixelButton(title: "RESET SYMBOL")
    private let priNote = NSTextField(labelWithString: "")   // only holds the text; it is printed on the status line
    private var priEditing = false
    private var priOrder: [Walker.Reaction] = [], priOriginal: [Walker.Reaction] = []
    private var priHiddenViews: [NSView] = [], priHiddenLayers: [CALayer] = []
    private var edSpeed0 = 1.0   // the animation's speed when the editor opened
    private var playMonitor: Any?
    private var frameDrag: (p: CGPoint, dx: Double, dy: Double)?
    private var edFrames: Sprite?
    private var edOriginal = FrameEdit(seq: [], start: 0, end: 0, adj: [])
    private var edHidden: [(NSView, Bool)] = []
    private var edCurrent: FrameEdit { FrameEdit(seq: edSeq, start: edStart, end: edEnd, adj: edAdj) }
    private var edDirty: Bool { edCurrent != edOriginal || (speeds[key] ?? 1) != edSpeed0 }
    // The footer: one tool row of fixed 44x28 icon buttons (left: context action, centre: the bubble tab's size, right: groups laid out from an array,
    // never by hand-added offsets) and one status line under it.
    private let rowH: CGFloat = 44, statusH: CGFloat = 16, btnW: CGFloat = 44, btnH: CGFloat = 28, btnGap: CGFloat = 6, groupGap: CGFloat = 14
    private var footerH: CGFloat { 8 + rowH + 2 + statusH + 4 }
    private let dividers: [NSView] = (0..<3).map { _ in
        let v = NSView(); v.wantsLayer = true; v.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.3).cgColor; v.isHidden = true; return v }
    private var noteTimer: DispatchWorkItem?
    private var lastSaid = ""
    // Interaction state (selection, Auto / Custom, staged undo, drag, tours).
    private var customStaged: Set<String> = [], autoStaged: Set<String> = []   // animations edited by hand / reset to Auto since the last Save
    private struct LookSnap { var looks: [String: Look]; var dirty: Set<String>; var custom: Set<String>; var auto: Set<String>; var speeds: [String: Double]; var group: Set<String> }
    private var lookUndo: [LookSnap] = [], lookRedo: [LookSnap] = []
    private var lastPush: (kind: String, at: Date)?
    private var paused = false
    private var onion = UserDefaults.standard.object(forKey: "onionSkin") as? Bool ?? true   // the Walk picture faintly behind other animations
    private var selAnchor: String?
    private var toastAction: (title: String, run: () -> Void)?
    private var pendingLeave: (() -> Void)?
    private var savedCache: [String: [Double]] = [:], autoCache: [String: [Double]] = [:], userSizedCache = false
    private let actionsButton = PixelButton(title: "ACTIONS")
    private let revertButton = PixelButton(title: "REVERT")
    private let helpButton = PixelButton(title: "?")
    private let shinyButton = PixelButton(title: "*")   // Shiny: alternate colours (hidden when the buddy has no shiny art)
    private var tourReplay = false   // a replay never touches the first-run pref
    private let onionToggle = PixelToggle(label: "ONION SKIN")
    private let unsavedBar = NSView()
    private let tourCard = NSView()
    private let tourText = NSTextField(wrappingLabelWithString: "")
    private let tourNext = PixelButton(title: "NEXT")
    private let tourSkip = PixelButton(title: "SKIP")
    private var tourStep = -1
    private var readoutHide: DispatchWorkItem?
    private let readout = CATextLayer()
    private var hoverWork: DispatchWorkItem?, hoverKey: String?, hoverSprite: Sprite?, hoverIdx = 0
    private var actionsPop: NSPopover?
    private let facingLabel = NSTextField(labelWithString: "")
    private var showing = ""
    private var typer: Timer?
    private var started = false
    override var isFlipped: Bool { true }

    private static let reactions: [(title: String, key: String, text: String)] = [
        ("Build passed", "cheer", "%@ cheered! The build passed!"),
        ("Build failed", "sad", "%@ is hurt. The build failed..."),
        ("Drive pulled", "pain", "Ouch! %@ was hurt! A drive was pulled out!"),
        ("Low battery", "sad", "%@ is getting tired. Battery is low!"),
        ("Claude waits", "idle", "%@ is waiting for you. Claude needs an answer!"),
        ("Music", "dance", "%@ is dancing to the music!"),
        ("Bedtime", "sleep", "%@ is fast asleep. Zzz..."),
    ]
    private static let moodNames = ["walk": "Walk", "idle": "Idle", "sleep": "Sleep", "cheer": "Hop", "sad": "Hurt", "pain": "Pain", "work": "Charge", "dance": "Dance"]

    init(app: AppDelegate, frame: NSRect) {
        self.app = app
        tabChips = [PixelTab(kind: 0), PixelTab(kind: 1), PixelTab(kind: 2)]
        super.init(frame: frame)
        path = app.spritePath
        loadBarSettings()
        bubbleDX = app.walker.bubbleDX; bubbleDY = app.walker.bubbleDY; bubbleScale = app.walker.bubbleScale
        bubbleLayer.bounds = CGRect(x: 0, y: 0, width: 16 * Self.bubbleK * bubbleScale, height: 16 * Self.bubbleK * bubbleScale)
        applyBubbleLook()
        facing = app.walkRow(for: path)   // opens on what the bar shows: forward by default
        wantsLayer = true
        arena.cornerRadius = 14; arena.cornerCurve = .continuous; arena.masksToBounds = true
        arena.borderWidth = 2; arena.borderColor = NSColor(srgbRed: 0.25, green: 0.22, blue: 0.3, alpha: 1).cgColor
        layer?.addSublayer(arena)
        spriteLayer.magnificationFilter = .nearest
        spriteLayer.minificationFilter = .nearest
        flash.backgroundColor = NSColor.white.cgColor
        flash.opacity = 0
        addSubview(compass); addSubview(dialogue); dividers.forEach { addSubview($0) }
        prevBuddy.onTap = { [weak self] in self?.step(-1) }
        nextBuddy.onTap = { [weak self] in self?.step(1) }
        prevBuddy.setAccessibilityLabel("Previous Pokémon"); nextBuddy.setAccessibilityLabel("Next Pokémon")
        saveButton.icon = PixelButton.floppy; saveButton.dim = true; saveButton.setAccessibilityLabel("Save to menu bar")
        saveButton.onTap = { [weak self] in self?.save() }
        let tips: [(TipView, String)] = [
            (saveButton, Tips.save), (syncButton, Tips.sync), (priorityButton, Tips.editPriority), (playButton, Tips.play),
            (dupButton, Tips.dupFrame), (delButton, Tips.delFrame), (resetFrameButton, Tips.resetFrame), (undoButton, Tips.undo), (redoButton, Tips.redo),
            (priReset, Tips.resetPriority), (flipChip, Tips.flip), (bubbleReset, Tips.resetBubble), (prevBuddy, Tips.prevBuddy), (nextBuddy, Tips.nextBuddy),
            (stripPrev, Tips.prevAnimation), (stripNext, Tips.nextAnimation), (symPrev, Tips.prevSymbol), (symNext, Tips.nextSymbol), (animPrev, Tips.prevAnimation), (animNext, Tips.nextAnimation), (allChip, Tips.allAnimations), (barToggle, Tips.windowGuide),
            (tabChips[0], Tips.tabBuddy), (tabChips[1], Tips.tabBubble), (tabChips[2], Tips.tabReactions), (speedSteps, Tips.speed), (sizeBar, Tips.size),
            (offsetBar, Tips.height), (scaleChip, Tips.scaleChip), (moveButton, Tips.move),
        ]
        for (v, t) in tips { v.tip = t }
        dupButton.onTap = { [weak self] in self?.duplicateFrame() }
        delButton.onTap = { [weak self] in self?.deleteFrame() }
        frameStrip.onTrimBegin = { [weak self] in self?.rangeFresh = true }
        frameStrip.onTrim = { [weak self] s, e in
            guard let self else { return }
            self.stopPlay(); if self.rangeFresh { self.pushUndo(); self.rangeFresh = false }; self.edStart = s; self.edEnd = e
            self.dimTimeline(); self.refreshSave()
        }
        frameStrip.padX = 8
        frameStrip.onContext = { [weak self] k, tile, e in self?.showFrameMenu(k, tile, e) }
        scaleChip.onTap = { [weak self] in self?.resetPicture() }
        for f in [pictureReadout, playsReadout] { f.font = .monospacedSystemFont(ofSize: 10, weight: .bold); f.textColor = Theme.inkSoft; f.lineBreakMode = .byClipping }
        playsReadout.alignment = .right
        frameStrip.onPick = { [weak self] k in
            guard let self else { return }
            self.stopPlay(); self.edSel = Int(k) ?? 0; self.frameStrip.select(k); self.showSelected()
        }
        dupButton.symbol = "plus.square.on.square"; dupButton.setAccessibilityLabel("Copy picture")
        delButton.symbol = "trash"; delButton.setAccessibilityLabel("Delete picture")
        resetFrameButton.symbol = "arrow.counterclockwise"; resetFrameButton.setAccessibilityLabel("Reset picture")
        undoButton.symbol = "arrow.uturn.backward"; undoButton.setAccessibilityLabel("Undo")
        redoButton.symbol = "arrow.uturn.forward"; redoButton.setAccessibilityLabel("Redo")
        priorityButton.onTap = { [weak self] in self?.enterPriority() }
        priReset.onTap = { [weak self] in
            guard let self else { return }
            self.priOrder = Walker.defaultPriority; self.priStack.order = self.priOrder.map { $0.rawValue }; self.refreshSave()
        }
        priStack.onReorder = { [weak self] o in self?.priOrder = o.compactMap(Walker.Reaction.init(rawValue:)); self?.refreshSave() }
        priNote.font = .monospacedSystemFont(ofSize: 10, weight: .bold); priNote.textColor = Theme.inkSoft
        priNote.stringValue = "Drag a row up or down. When two things happen at once, the higher one gets the speech bubble."
        priNote.lineBreakMode = .byWordWrapping; priNote.maximumNumberOfLines = 3
        [priorityButton, priStack, priReset].forEach { addSubview($0) }
        [priStack, priReset].forEach { $0.isHidden = true }
        priReset.symbol = "arrow.counterclockwise"; priReset.setAccessibilityLabel("Reset symbol priority")
        priorityButton.symbol = "list.number"; syncButton.setAccessibilityLabel("Re-sync")
        undoButton.onTap = { [weak self] in guard let self else { return }; if self.editing { self.undoEdit() } else { self.undoLooks() } }
        redoButton.onTap = { [weak self] in guard let self else { return }; if self.editing { self.redoEdit() } else { self.redoLooks() } }
        frameStrip.onReorder = { [weak self] from, to in
            guard let self, self.edSeq.indices.contains(from) else { return }
            self.stopPlay(); self.pushUndo()
            let q = self.edSeq.remove(at: from), a = self.edAdj.remove(at: from)
            self.edSeq.insert(q, at: to); self.edAdj.insert(a, at: to)
            self.edSel = to; self.reloadTimeline(); self.showSelected(); self.refreshSave()
        }
        playButton.symbol = "play.fill"; playButton.setAccessibilityLabel("Play")
        playButton.onTap = { [weak self] in self?.playing == true ? self?.stopPlay() : self?.startPlay() }
        resetFrameButton.onTap = { [weak self] in self?.resetPicture() }
        playButton.setAccessibilityLabel("Play")
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, undoButton, redoButton, pictureReadout, playsReadout, scaleChip].forEach { addSubview($0) }
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, pictureReadout, playsReadout, scaleChip].forEach { $0.isHidden = true }
        syncButton.symbol = "arrow.triangle.2.circlepath"
        syncButton.onTap = { [weak self] in self?.resyncCommand() }
        addSubview(syncButton)
        [prevBuddy, nextBuddy, nameLabel, saveButton].forEach(addSubview)
        nameLabel.onChange = { [weak self] in self?.needsLayout = true }
        prevBuddy.isHidden = true; nextBuddy.isHidden = true   // no previous / next Pokémon buttons here (the arrow comes back only as the editors' Back)
        facingLabel.font = .monospacedSystemFont(ofSize: 9, weight: .heavy); facingLabel.textColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.95); facingLabel.alignment = .center
        facingLabel.wantsLayer = true; facingLabel.drawsBackground = false
        facingLabel.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.92).cgColor; facingLabel.layer?.cornerRadius = 3
        facingLabel.isHidden = true; addSubview(facingLabel)   // kept for the self-test, not shown
        speedSteps.onChange = { [weak self] v in
            guard let self else { return }
            self.pushLookUndo("speed"); self.speeds[self.key] = v     // remembered for this animation of this Pokémon (and saved with the button)
            self.spriteLayer.speed = Float(v)
            self.refreshSave()
        }
        addSubview(speedSteps)
        for i in 0..<3 {   // edit the character (its silhouette) or the bubble (its black speech bubble)
            let c = tabChips[i]
            c.onTap = { [weak self] in self?.setTab(i) }
            c.frame.size = NSSize(width: 52, height: 34)
            addSubview(c)
        }
        barToggle.isOn = showBar; barToggle.symbol = "rectangle.dashed"
        barToggle.onTap = { [weak self] in
            guard let self else { return }
            self.showBar.toggle(); UserDefaults.standard.set(self.showBar, forKey: "previewBar")
            self.barToggle.isOn = self.showBar
            self.applyBar(animated: true)
        }
        addSubview(barToggle)
        strip.onPick = { [weak self] k in self?.pick(k) }
        strip.onGhost = { [weak self] k in self?.toggleGhost(k) }
        strip.onSelect = { [weak self] k, m in self?.selectAnimation(k, m) }
        strip.onHover = { [weak self] k, on in self?.hoverPlay(k, on) }
        strip.onContext = { [weak self] k, tile, e in self?.showTileMenu(k, tile, e) }
        strip.onDouble = { [weak self] k in self?.resetToAuto([k]) }
        addSubview(strip)
        stripPrev.onTap = { [weak self] in self?.stepAnimation(-1) }
        stripNext.onTap = { [weak self] in self?.stepAnimation(1) }
        addSubview(stripPrev); addSubview(stripNext)
        sizeBar.onChange = { [weak self] v in
            guard let self else { return }
            self.pushLookUndo("size"); self.sizePt = CGFloat(v); self.sizeChanged = true; self.refreshSave()
            CATransaction.begin(); CATransaction.setDisableActions(true); self.fit(); CATransaction.commit()
        }
        sizeBar.unit = "pt"
        sizeBar.onStateTap = { [weak self] in guard let self else { return }; self.resetToAuto(self.selectedKeys) }
        addSubview(sizeBar)
        bubbleReset.onTap = { [weak self] in
            guard let self else { return }
            self.bubbleDX = 0; self.bubbleDY = 0; self.bubbleFlip = false; self.bubbleChanged = true
            self.applyScale(1)
            for k in self.editScope where k != self.key && self.has(k) {   // the scope goes back to the defaults (not by delta)
                var l = self.looks[k] ?? self.baseLook(for: k); l.bx = 0; l.by = 0; l.bs = 1; l.flip = false
                self.looks[k] = l; self.dirtyLooks.insert(k)
            }
            self.syncBase = self.draftLook
            CATransaction.begin(); CATransaction.setDisableActions(true); self.applyBubbleLook(); self.placeBubble(); self.fit(); CATransaction.commit()
            self.refreshSave()
        }
        bubbleReset.symbol = "arrow.counterclockwise"; bubbleReset.setAccessibilityLabel("Reset bubble position"); bubbleReset.frame.size = NSSize(width: 44, height: 28)
        addSubview(bubbleReset)
        symStrip.onPick = { [weak self] n in self?.pickSymbol(n) }
        addSubview(symStrip); buildSymbols()
        symPrev.onTap = { [weak self] in self?.stepSymbol(-1) }; symNext.onTap = { [weak self] in self?.stepSymbol(1) }
        addSubview(symPrev); addSubview(symNext)
        animPrev.onTap = { [weak self] in self?.stepAnimation(-1) }; animNext.onTap = { [weak self] in self?.stepAnimation(1) }
        allChip.symbol = "rectangle.stack"; allChip.setAccessibilityLabel("All animations"); allChip.isOn = bubbleAll
        allChip.switchTint = (ToggleControl.ballRed, NSColor(srgbRed: 0.35, green: 0.28, blue: 0.30, alpha: 0.9))   // red = every animation gets the bubble; grey = only this one; never teal
        allChip.setAccessibilityValue(bubbleAll ? "on" : "off")
        allChip.onTap = { [weak self] in self?.toggleBubbleAll() }
        bubbleState.font = .monospacedSystemFont(ofSize: 9, weight: .heavy); bubbleState.alignment = .center; bubbleState.textColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.85)
        [animPrev, animNext, allChip, bubbleState].forEach { addSubview($0) }
        bubbleState.toolTip = Tips.bubbleState
        flipChip.onTap = { [weak self] in
            guard let self else { return }
            self.pushLookUndo("flip"); self.bubbleFlip.toggle(); self.bubbleChanged = true; self.refreshSave()
            CATransaction.begin(); CATransaction.setDisableActions(true); self.applyBubbleLook(); self.fit(); CATransaction.commit()
        }
        flipChip.symbol = "flip.horizontal.fill"; flipChip.setAccessibilityLabel("Flip bubble"); flipChip.frame.size = NSSize(width: 44, height: 28)
        addSubview(flipChip)
        groupChip.symbol = "checkmark.square"; groupChip.setAccessibilityLabel("Select all animations")
        groupChip.tip = Tips.selectAll
        groupChip.onTap = { [weak self] in guard let self else { return }; self.groupKeys.count > 1 ? self.clearSelection() : self.selectAll() }
        addSubview(groupChip)
        actionsButton.symbol = "ellipsis.circle"; actionsButton.setAccessibilityLabel("Actions")
        actionsButton.tip = Tips.actions
        actionsButton.onTap = { [weak self] in self?.showActions() }
        addSubview(actionsButton); actionsButton.isHidden = true   // retired: its items live on the left row and in Settings > Looks
        revertButton.symbol = "arrow.uturn.backward.circle"; revertButton.setAccessibilityLabel("Revert")
        revertButton.onTap = { [weak self] in self?.revertTapped() }
        addSubview(revertButton)
        onionToggle.symbol = "square.on.square.dashed"; onionToggle.isOn = onion
        onionToggle.tip = Tips.onion
        onionToggle.onTap = { [weak self] in
            guard let self else { return }
            self.onion.toggle(); UserDefaults.standard.set(self.onion, forKey: "onionSkin"); self.onionToggle.isOn = self.onion
            self.refreshGhosts(); self.fit()
        }
        addSubview(onionToggle)
        readout.fontSize = 10; readout.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .heavy); readout.alignmentMode = .center; readout.contentsScale = 2
        readout.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.92).cgColor; readout.cornerRadius = 4; readout.isHidden = true
        unsavedBar.wantsLayer = true; unsavedBar.layer?.backgroundColor = NSColor(srgbRed: 0.99, green: 0.93, blue: 0.80, alpha: 1).cgColor; unsavedBar.layer?.cornerRadius = 8; unsavedBar.isHidden = true
        addSubview(unsavedBar)
        tourCard.wantsLayer = true; tourCard.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.96).cgColor; tourCard.layer?.cornerRadius = 8; tourCard.isHidden = true
        tourText.font = .monospacedSystemFont(ofSize: 11, weight: .semibold); tourText.textColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1); tourText.maximumNumberOfLines = 3
        tourNext.onTap = { [weak self] in self?.tourAdvance() }
        tourSkip.onTap = { [weak self] in self?.endTour() }
        helpButton.onTap = { [weak self] in self?.replayTour() }; helpButton.tip = Tips.replayTour; helpButton.setAccessibilityLabel("Replay the tour")
        addSubview(helpButton)
        shinyButton.symbol = "sparkles"; shinyButton.tip = Tips.shiny; shinyButton.setAccessibilityLabel("Shiny: alternate colours")
        shinyButton.onTap = { [weak self] in guard let self, let p = self.path else { return }; self.app.setShiny(!self.app.isShiny(p), for: p) }
        addSubview(shinyButton)
        NotificationCenter.default.addObserver(forName: .shinyChanged, object: nil, queue: .main) { [weak self] _ in self?.shinyRefresh() }
        tourCard.addSubview(tourText); tourCard.addSubview(tourNext); tourCard.addSubview(tourSkip); addSubview(tourCard)
        eventsPanel.onChange = { [weak self] id, key in
            guard let self else { return }
            self.eventDraft[id] = key
            self.refreshSave()
        }
        setTab(0)
        moveButton.isHidden = true   // its job moved: drag the buddy
        offsetBar.onChange = { [weak self] v in
            guard let self else { return }
            self.pushLookUndo("offset"); self.offsetPt = CGFloat(v); self.offsetChanged = true; self.refreshSave()
            CATransaction.begin(); CATransaction.setDisableActions(true); self.fit(); CATransaction.commit()
        }
        addSubview(offsetBar); offsetBar.isHidden = true   // height is set by dragging the buddy (MOVE)
        moveButton.symbol = "hand.draw.fill"; moveButton.setAccessibilityLabel("Move"); moveButton.tip = Tips.move
        moveButton.onTap = { [weak self] in self?.moveMode == true ? self?.exitMove() : self?.enterMove() }
        addSubview(moveButton)
        loadSpeeds()
        loadBarSettings()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: What the Pokémon has

    private var variants: [PackState: String] { path.map { packVariants(of: $0) } ?? [:] }
    private var extras: [String: String] { app.packExtras(for: path) }

    /// The file of an animation: a mood's own file, or an extra's (`x:<Name>`); nil when the Pokémon has none.
    private func file(_ k: String) -> String? {
        guard let path else { return nil }
        if k.hasPrefix("x:") { return extras[String(k.dropFirst(2))] }
        guard let s = PackState(rawValue: k) else { return nil }
        return s == .walk ? path : variants[s]
    }

    /// Plain sprites only have a walk picture (and can "sleep" lying on their side); packs have what they have.
    private func has(_ k: String) -> Bool {
        if k == "walk" { return path != nil }
        if k == "sleep", variants.isEmpty { return path != nil }
        return file(k) != nil
    }

    private var buddyName: String { path.map { spriteDisplayName($0) } ?? "BUDDY" }

    /// The size and stand height of the Pokémon shown: the bar's live values when it is the one on the bar, else its own saved ones.
    private func loadBarSettings() {
        groupKeys = []; syncBase = nil; customStaged = []; autoStaged = []; lookUndo = []; lookRedo = []; lastPush = nil
        reloadCaches()
        eventDraft = app.eventChoices(for: path); rebuildEvents()
        looks = [:]; dirtyLooks = []; faceEdited = []
        for (k, d) in app.variantLooks(for: path) { looks[k] = Look(size: d[0], offset: d[1], bx: d[2], by: d[3], bs: d[4], face: d.count > 5 ? Int(d[5]) : 7, flip: d.count > 6 && d[6] > 0, dx: d.count > 7 ? d[7] : 0) }
        if looks["walk"] != nil { looks["walk"]?.face = app.walkRow(for: path) }   // the bar's walking angle is the truth for the walk
        applyLook(looks[key] ?? baseLook)
    }

    private func loadSpeeds() { speeds = app.animationSpeeds(for: path) }

    // MARK: Browsing and saving

    /// The previous / next Pokémon in the same folder (franchise) as the one showing.
    /// Shiny was switched: the same animation again, from the other set of pictures (staged edits and looks stay, they are shared).
    private func shinyRefresh() {
        shinyButton.isOn = app.isShiny(path)
        if !editing, has(key) { show(key, message: nil) }
        needsLayout = true
    }

    private func step(_ d: Int) { if editing { return }; askUnsaved { [weak self] in self?.doStep(d) } }
    private func doStep(_ d: Int) {
        guard let path else { return }
        let group = app.spriteGroups().first { $0.files.contains { $0.path == path } }?.files ?? []
        guard let i = group.firstIndex(where: { $0.path == path }), !group.isEmpty else { return }
        self.path = group[(i + d + group.count) % group.count].path
        loadSpeeds(); loadBarSettings()
        facingChanged = false
        rebuildExtras()
        show("walk", message: "A wild \(buddyName.uppercased()) appeared!", flashIt: true)
        ensureBuddyLooks()
    }

    /// A buddy opened in the studio always has its looks: solved and stored at once if it has none, then shown (unless the user already edited something).
    private func ensureBuddyLooks() {
        guard let p = path else { return }
        app.ensureLooks(p) { [weak self] in
            guard let self, self.path == p, self.dirtyLooks.isEmpty, !self.anyEdit else { return }
            self.loadBarSettings(); self.show(self.key, message: nil); self.fit()
        }
    }

    /// Shows another Pokémon in the studio (asks about unsaved changes first). The bar keeps whoever is out.
    func showBuddy(_ newPath: String) {
        guard newPath != path, !editing, !priEditing else { return }
        askUnsaved { [weak self] in self?.doShowBuddy(newPath) }
    }
    private func doShowBuddy(_ newPath: String) {
        self.path = newPath
        loadSpeeds(); loadBarSettings()
        facingChanged = false
        rebuildExtras()
        show("walk", message: "A wild \(buddyName.uppercased()) appeared!", flashIt: true)
        ensureBuddyLooks()
    }

    /// Puts what is shown on the real buddy: the Pokémon, the walking angle and the animation speeds.
    private func save() {
        guard path != nil, !savingNow else { return }
        savingNow = true
        saveButton.dim = false; saveButton.busy = true   // a progress circle while it saves
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            self.performSave()
            self.saveButton.busy = false
            self.saveButton.icon = PixelButton.tick; self.saveButton.dim = false; self.saveButton.dot = false   // then a tick for a moment
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                self.savingNow = false
                self.refreshSave()
            }
        }
    }

    private func performSave() {
        if priEditing { app.setReactionPriority(priOrder); priOriginal = priOrder; note("Priority saved"); return }
        if let path, eventDraft != app.eventChoices(for: path) { app.setEventChoices(path, eventDraft) }   // the Events pane's picks
        if editing { performSaveFrames(); return }   // in the frame editor the same button saves that animation's picture edits
        guard let path else { return }
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key); if facingChanged { faceEdited.insert(key) } }
        for k in dirtyLooks { if let l = looks[k] { app.setVariantLook(path: path, key: k, values: [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx]) } }
        // The walk variation is the one that crosses the bar, so its values also go to the real buddy.
        let w = dirtyLooks.contains("walk") ? looks["walk"] : nil
        // The mirrored side view takes over from Flip Direction: with art for it the bar uses that art, without it the buddy walks flipped.
        // Any direction works the same way: with art of its own the bar uses it; without, the buddy wears the opposite direction's art and walks flipped.
        let wf = w?.face ?? 2, angles = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
        let ownArt = wf == 2 || FileManager.default.fileExists(atPath: angles.appendingPathComponent("walk-\(wf).gif").path)
        let mirrored = w != nil && !ownArt
        let barFacing = mirrored ? Self.mirrorRow(wf) : wf
        app.savePreview(path: path, facing: w != nil ? (barFacing == 2 || FileManager.default.fileExists(atPath: angles.appendingPathComponent("walk-\(barFacing).gif").path) ? barFacing : 2) : nil, speeds: speeds, bubble: w.map { (CGFloat($0.bx), CGFloat($0.by)) }, bubbleScale: w.map { CGFloat($0.bs) }, size: w.map { CGFloat($0.size) }, offset: w.map { CGFloat($0.offset) }, bubbleFlip: w?.flip)
        if w != nil, path == app.spritePath { app.setFlip(mirrored) }
        for k in autoStaged { if let l = looks[k] { app.setAutoRecord(path, k, [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx]) } }   // reset to Auto: what is saved is what the app fitted
        if autoStaged.contains("walk") { app.clearUserSized(path) }
        autoStaged = []; customStaged = []
        dirtyLooks = []; faceEdited = []; shiftChanged = false; facingChanged = false; bubbleChanged = false; scaleChanged = false; sizeChanged = false; offsetChanged = false
        reloadCaches(); refreshSave()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { typer?.invalidate(); typer = nil; removeHelpMonitor(); return }
        installHelpMonitor()
        if !started { started = true; showHelpHintOnce(); attachResync(); refreshSyncButton(); refreshStatusAction(); rebuildExtras(); layout(); appear(); if stored(UserDefaults.standard.object(forKey: "seenStudioTour"), 0...1, 0) < 1 { startTour() } }
    }

    // MARK: Help on right-click (or Ctrl-click): a one-line bubble; animation tiles get a small menu with Help as its last row

    private var helpMonitor: Any?
    private func installHelpMonitor() {
        guard helpMonitor == nil else { return }
        helpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] e in
            guard let self, let w = self.window, e.window === w else { return e }
            guard e.type == .rightMouseDown || e.modifierFlags.contains(.control) else { return e }
            return self.showHelp(for: e.locationInWindow, event: e) ? nil : e
        }
    }
    private func removeHelpMonitor() { if let m = helpMonitor { NSEvent.removeMonitor(m) }; helpMonitor = nil; Tip.hide() }
    /// Shows the help of the control under `windowPoint`. Returns false when there is nothing to say there.
    @discardableResult
    func showHelp(for windowPoint: NSPoint, event: NSEvent? = nil) -> Bool {
        guard let w = window, let content = w.contentView, var v = content.hitTest(windowPoint) else { return false }
        if let sv = v as? StageView, let t = sv.ringHelp(at: windowPoint) { Tip.show(t, from: sv); return true }
        while !(v is TipView) { guard let up = v.superview else { return false }; v = up }
        let tv = v as! TipView
        if let tile = tv as? FilmTile, let c = tile.onContext, let event { c(event); return true }
        guard let text = tv.tipText(at: tv.convert(windowPoint, from: nil)), !text.isEmpty else { return false }
        Tip.show(text, from: tv)
        return true
    }
    /// The tile's menu: Edit sprite frames, Reset to Auto, Select only this, Help.
    private func showTileMenu(_ k: String, _ tile: FilmTile, _ e: NSEvent) {
        menuHolders = []
        let m = NSMenu(); m.autoenablesItems = false
        func add(_ title: String, _ run: @escaping () -> Void) {
            let h = MenuAction(run); menuHolders.append(h)
            let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""); it.target = h; m.addItem(it)
        }
        // Edit sprite frames…: this tile becomes the only selection and the shown animation, then the frame editor opens (never on a group).
        let canEdit = !editing && !priEditing && has(k) && file(k).flatMap { decode($0) }.map { !$0.frames.isEmpty } == true
        add("Edit sprite frames…") { [weak self] in self?.selectAnimation(k, []); self?.enterEditor() }
        if let it = m.items.last { it.isEnabled = canEdit; it.toolTip = canEdit ? Tips.editFrames : Tips.editFramesOff }
        m.addItem(.separator())
        add("Reset to Auto") { [weak self] in self?.resetToAuto([k]) }
        add("Select only this") { [weak self] in self?.selectAnimation(k, []) }
        m.addItem(.separator())
        add("Help") { [weak tile] in if let tile, let t = tile.tipText(at: NSPoint(x: tile.bounds.midX, y: tile.bounds.midY)) { Tip.show(t, from: tile) } }
        NSMenu.popUpContextMenu(m, with: e, for: tile)
    }
    private var menuHolders: [MenuAction] = []
    private func showHelpHintOnce() {
        guard stored(UserDefaults.standard.object(forKey: "seenHelpHint"), 0...1, 0) < 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.window != nil, self.tourStep < 0 else { return }
            UserDefaults.standard.set(1, forKey: "seenHelpHint")
            self.note("Right-click any control for help")
        }
    }

    private let topH: CGFloat = 40
    private let groundH: CGFloat = 74     // the dark ground band under the platform: just tall enough for the animation strip
    private var groundTop: CGFloat { sceneH - groundH }
    private var floorY: CGFloat { groundTop * 0.82 }   // the platform's centre line
    /// The scene takes the height the controls below it leave over (no empty space under the window), never less than 250.
    private var sceneH: CGFloat { max(250, bounds.height - (topH + footerH)) }

    override func layout() {
        super.layout()
        let w = bounds.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        arena.frame = CGRect(x: 0, y: topH, width: w, height: sceneH)
        flash.frame = arena.bounds
        paintArena()
        placeSprite()
        CATransaction.commit()
        // Header zone (40 pt): the name on the left, the three tabs in the centre, Save on the right.
        prevBuddy.frame = NSRect(x: 0, y: 5, width: 28, height: 30)
        let backArrow = editing || priEditing   // the arrow beside the name only exists as the editors' Back
        let nameX: CGFloat = backArrow ? 34 : 0, nameMax = max((w - 160) / 2 - 8 - nameX, 60)   // up to the tab chips
        let onBubble = tab == 1 && !backArrow   // Bubble tab: [<] NAME · ANIMATION [>] [shiny]
        let arrowW: CGFloat = 22, arrowGap: CGFloat = 2
        shinyButton.isHidden = backArrow || !app.hasShinyArt(path)
        shinyButton.isOn = app.isShiny(path)
        if onBubble {
            let plateMax = max(nameMax - 2 * (arrowW + arrowGap) - (shinyButton.isHidden ? 0 : 36), 40)
            animPrev.frame = NSRect(x: 0, y: 3, width: arrowW, height: 34)
            nameLabel.frame = NSRect(x: arrowW + arrowGap, y: 5, width: min(max(nameLabel.idealWidth, 60), plateMax), height: 26)
            animNext.frame = NSRect(x: nameLabel.frame.maxX + arrowGap, y: 3, width: arrowW, height: 34)
            nextBuddy.frame = NSRect(x: 164, y: 5, width: 28, height: 30)
            shinyButton.frame = NSRect(x: animNext.frame.maxX + 6, y: 5, width: 30, height: 30)
        } else {
            nameLabel.frame = NSRect(x: nameX, y: 5, width: min(max(nameLabel.idealWidth, 60), nameMax), height: 26)
            nextBuddy.frame = NSRect(x: 164, y: 5, width: 28, height: 30)
            shinyButton.frame = NSRect(x: nameLabel.frame.maxX + 6, y: 5, width: 30, height: 30)
        }
        saveButton.frame = NSRect(x: w - 36 - 44, y: 5, width: 44, height: 30)
        revertButton.frame = NSRect(x: w - 36 - 44 - 6 - 44, y: 5, width: 44, height: 30)
        revertButton.isHidden = backArrow || !hasUnsaved
        helpButton.frame = NSRect(x: w - 30, y: 5, width: 30, height: 30); helpButton.isHidden = backArrow
        tabChips[0].frame.origin = NSPoint(x: (w - 160) / 2, y: 3)
        tabChips[1].frame.origin = NSPoint(x: tabChips[0].frame.minX + 54, y: 3)
        tabChips[2].frame.origin = NSPoint(x: tabChips[0].frame.minX + 108, y: 3)
        eventsPanel.frame = NSRect(x: 0, y: topH, width: w, height: sceneH)
        // Stage zone: only what acts on the picture.
        compass.isHidden = true
        compass.forwardEast = !Self.walksWest(facing)
        compass.frame = NSRect(x: 12, y: topH + 10, width: 96, height: 16)
        undoButton.isHidden = tab == 2 || priEditing; redoButton.isHidden = undoButton.isHidden   // placed by the footer, left of Re-sync
        barToggle.frame = NSRect(x: 10, y: topH + 10, width: 28, height: 24)   // the window guide, icon only
        onionToggle.frame = NSRect(x: 44, y: topH + 10, width: 28, height: 24)   // onion skin, beside it
        onionToggle.isHidden = tab != 0 || editing || priEditing
        speedSteps.frame = NSRect(x: w - 104 - 8, y: topH + 8, width: 104, height: 34)
        priorityButton.frame = NSRect(x: w - 8 - btnW, y: topH + 8, width: btnW, height: btnH)   // Bubble tab: the stage corner the speed steps use on the Buddy tab
        let barH = min(140, sceneH * 0.4), barY = max(topH + groundTop * 0.5 - barH / 2, topH + 8 + 34 + 6)   // short bars, centred on the sides of the scene, clear of the speed dial
        sizeBar.frame = NSRect(x: w - 60, y: barY, width: 52, height: barH)
        offsetBar.frame = NSRect(x: 8, y: barY, width: 36, height: barH)
        let fw: CGFloat = 140   // the facing plate: fixed width, centred at the top of the stage
        facingLabel.frame = NSRect(x: (w - fw) / 2, y: topH + 14, width: fw, height: 15)
        let bandY = topH + groundTop + (groundH - 50) / 2    // the animation strip sits in the ground band
        stripPrev.frame = NSRect(x: 8, y: bandY + 8, width: 22, height: 34); stripNext.frame = NSRect(x: w - 8 - 22 - 0, y: bandY + 8, width: 22, height: 34)
        strip.frame = NSRect(x: 36, y: bandY, width: w - 72, height: 50)
        symPrev.frame = NSRect(x: 8, y: bandY + 8, width: 22, height: 34); symNext.frame = stripNext.frame   // the symbol strip mirrors the animation strip
        symStrip.frame = NSRect(x: 36, y: bandY, width: w - 72, height: 50)
        if editing {   // the timeline: Play on its left, the strip filling the rest of the ground band
            playButton.frame = NSRect(x: 10, y: bandY + 4, width: 46, height: 42)
            frameStrip.frame = NSRect(x: 64, y: bandY, width: max(w - 64 - 12, 40), height: 50)
        } else { frameStrip.frame = strip.frame }
        priStack.frame = NSRect(x: 70, y: topH + (sceneH - (4 * PriorityStack.rowH + 3 * PriorityStack.gap)) / 2, width: w - 140, height: 4 * PriorityStack.rowH + 3 * PriorityStack.gap)
        if editing { placeEditedSprite() }
        layoutFooter(w)
        rebuildGuides()
    }

    /// The groups of buttons on the right of the tool row, left to right (what is hidden is skipped, so nothing leaves a hole).
    private var rightGroups: [[NSView]] {
        if editing { return [[dupButton, delButton, resetFrameButton], [undoButton, redoButton]] }   // picture actions, a divider, then Undo / Redo (the whole session)
        if priEditing { return [[priReset]] }
        switch tab {
        case 0: return [[undoButton, redoButton], [groupChip]]   // Re-sync is the left slot; the three-dot menu is gone
        case 1: return [[undoButton, redoButton], [bubbleReset, allChip]]   // Bubble tab: Undo / Redo | Reset, All animations at the right edge
        default: return []
        }
    }

    /// Footer zone: one tool row (context action | centre | groups) and the status line. The right groups are laid out from `rightGroups`, right to left
    /// with a fixed gap and a divider between groups; the character and bubble tabs end with the same two-button group, so Group sits at the same x on both.
    private func layoutFooter(_ w: CGFloat) {
        let top = topH + sceneH + 8, by = top + (rowH - btnH) / 2
        dividers.forEach { $0.isHidden = true }
        var cursor = w, placed = false, d = 0
        for g in rightGroups.reversed() {
            let vs = g.filter { !$0.isHidden }
            if vs.isEmpty { continue }
            if placed, d < dividers.count {
                dividers[d].frame = NSRect(x: cursor - groupGap / 2, y: by + 2, width: 1, height: btnH - 4); dividers[d].isHidden = false; d += 1
                cursor -= groupGap
            }
            for v in vs.reversed() { v.frame = NSRect(x: cursor - btnW, y: by, width: btnW, height: btnH); cursor -= btnW + btnGap }
            cursor += btnGap
            placed = true
        }
        let rightEdge = cursor - (placed ? groupGap : 0)
        syncButton.frame = NSRect(x: 0, y: by, width: btnW, height: btnH)
        // Bubble tab, left to right: Default / Custom readout | Bubble size [slider] 1.2x | Flip | (spare room) | Undo Redo | Reset All animations.
        // The slider takes the room that is left (never under 30 pt). In a narrow window the readout goes first, then the size label, never a button.
        if tab == 1, !priEditing {
            let limit = rightEdge - 8, stW: CGFloat = 52 + btnGap, labW: CGFloat = 74, valW: CGFloat = 44, flipW = btnW + btnGap, minSlider: CGFloat = 30
            let avail = limit - 4
            let showState = avail >= stW + labW + valW + flipW + minSlider, showLabel = avail >= labW + valW + flipW + minSlider
            bubbleState.isHidden = !showState; scaleLabel.isHidden = !showLabel
            var x: CGFloat = 4
            if showState { bubbleState.frame = NSRect(x: x, y: by + 6, width: 52, height: 16); x += stW }
            if showLabel { scaleLabel.frame = NSRect(x: x, y: by + 6, width: 70, height: 16); x += labW }
            let sliderW = max(limit - x - valW - flipW, minSlider)
            scaleSlider.frame = NSRect(x: x, y: by + 2, width: sliderW, height: 24); x += sliderW + 8
            scaleValue.frame = NSRect(x: x, y: by + 6, width: 36, height: 16); x += valW
            flipChip.frame = NSRect(x: x, y: by, width: btnW, height: btnH)
        }
        // The status line: the dialogue, the sync note and the "edited together" messages share it. It is the first thing to go in a narrow window.
        dialogue.frame = NSRect(x: 4, y: top + rowH + 2, width: max(w - 8, 0), height: statusH)
        dialogue.isHidden = w < 360 || editing
        placeReadouts()
        if !editing && !priEditing { priorityButton.isHidden = tab != 1 }   // the frame editor opens from an animation tile's right-click menu
        layoutUnsavedBar(w, top: top); layoutTour(w)
    }

    private func setTab(_ i: Int) {
        if moveMode { exitMove() }   // another pane: the animation resumes
        tab = i
        for (n, c) in tabChips.enumerated() { c.isOn = n == i }
        let was = tab
        let bubble: [NSView] = [scaleLabel, scaleSlider, scaleValue, bubbleReset, flipChip, symStrip, symPrev, symNext, animPrev, animNext, allChip, bubbleState]
        [strip, stripPrev, stripNext].forEach { $0.isHidden = i != 0 }   // the bubble tab swaps the animation strip for the symbols
        if !editing && !priEditing { barToggle.isHidden = i == 2; [speedSteps, sizeBar].forEach { $0.isHidden = i != 0 } }   // the Bubble tab owns only bubble controls   // the Events pane covers the stage; keep the header and footer zones only
        refreshOverlap()
        syncButton.isHidden = i != 0 || editing || priEditing; moveButton.isHidden = true; dialLayer.isHidden = i != 0   // Move is retired: drag the buddy
        bubbleLayer.isHidden = i == 2 || editing || priEditing   // the bubble shows fully in the bubble editor and faintly beside the buddy (click it to open the editor)
        bubbleLayer.opacity = i == 1 ? 1 : 0.45
        if !editing && !priEditing { priorityButton.isHidden = i != 1 }
        if i == 2 { addSubview(eventsPanel, positioned: .above, relativeTo: nil); eventsPanel.frame = NSRect(x: 0, y: topH, width: bounds.width, height: sceneH) }
        eventsPanel.isHidden = i != 2
        groupChip.isHidden = i != 0; actionsButton.isHidden = true   // buddy-only: the Bubble tab has its own scope switch
        bubble.forEach { $0.isHidden = i != 1 }
        rebuildGuides()
        refreshBubbleChrome()
        if i == 1, was != 1 { say(bubbleScopeText) }
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    private var bubbleScopeText: String { bubbleAll ? "Bubble: all animations" : "Bubble: \(animTitle(key)) only" }
    private func animTitle(_ k: String) -> String { k.hasPrefix("x:") ? String(k.dropFirst(2)) : (Self.moodNames[k] ?? k) }
    private func toggleBubbleAll() {
        bubbleAll.toggle(); UserDefaults.standard.set(bubbleAll, forKey: "bubbleAll")
        syncBase = draftLook   // switching the scope is not an edit
        refreshBubbleChrome(); say(bubbleScopeText)
    }
    /// The Bubble tab's small readouts: the shown animation (a dot while its bubble has unsaved edits), Default / Custom, the scope switch.
    private func refreshBubbleChrome() {
        // The name plate carries the animation on the Bubble tab: NAME · ANIMATION, a dot while its bubble has unsaved edits (anyEdit: the edit is still in the draft).
        if !editing, !priEditing {
            if tab == 1 { nameLabel.stringValue = buddyName; nameLabel.secondary = animTitle(key) + (dirtyLooks.contains(key) || anyEdit ? " •" : ""); nameLabel.tip = Tips.bubblePlate }
            else { nameLabel.secondary = ""; nameLabel.tip = nil }
        }
        let d = draftLook, custom = d.bx != 0 || d.by != 0 || abs(d.bs - 1) > 0.001 || d.flip
        bubbleState.stringValue = custom ? "Custom" : "Default"
        bubbleState.textColor = custom ? NSColor(srgbRed: 0.45, green: 0.90, blue: 0.92, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.85)
        allChip.isOn = bubbleAll; allChip.setAccessibilityValue(bubbleAll ? "on" : "off")
    }

    /// What this Pokémon has, in the sprite's own words: its moods, then its other animations. Nothing the pack does not carry.
    private func animationItems() -> [(title: String, key: String)] {
        var items: [(String, String)] = []
        for s in PackState.allCases where has(s.rawValue) { items.append((Self.moodNames[s.rawValue] ?? s.rawValue, s.rawValue)) }
        for n in extras.keys.sorted() where n != "Hop" && n != "Charge" { items.append((n, "x:" + n)) }
        return items
    }

    /// Cuts one picture per animation from its own file (small, decoded once per Pokémon).
    private func rebuildMenus() {
        let items = animationItems().map { it -> (title: String, key: String, image: CGImage?) in
            (it.title, it.key, file(it.key).flatMap { ThumbCache.first(of: $0) })
        }
        strip.fitMarks = Dictionary(uniqueKeysWithValues: items.compactMap { it in (app.lowFlag(path ?? "", it.key) == true ? (it.key, "At the lowest height") : (app.fitFlag(path ?? "", it.key) == true ? (it.key, "At the largest size") : nil)) })
        strip.set(items, current: key)
        thumbs = [:]; for it in items { if let i = it.image { thumbs[it.key] = i } }
        rebuildEvents()
    }

    /// One row per event with the animations this Pokémon really has (nothing it lacks), "Usual" first.
    private func rebuildEvents() {
        let items = animationItems()
        eventsPanel.emptyNote = items.count < 2 ? "This buddy has only one animation, so there is nothing to choose from. Pokémon packs with several animations work here." : nil
        eventsPanel.rows = EventSlots.all.map { slot in
            var opts = [EventsPanel.Option(key: nil, name: "Usual", image: nil)]
            for it in items where it.key != "sleep" && (it.key != "walk" || slot.allowsWalk) && !(slot.statesOnly && it.key.hasPrefix("x:")) {
                opts.append(EventsPanel.Option(key: it.key, name: it.title, image: thumbs[it.key]))
            }
            let cur = eventDraft[slot.id]
            return EventsPanel.Row(id: slot.id, title: slot.title, caption: slot.caption, options: opts, index: opts.firstIndex { $0.key == cur } ?? 0)
        }
    }

    private func selectAnim(_ k: String) { strip.select(k) }

    // MARK: Frame editor

    private func enterEditor() {
        if moveMode { exitMove() }
        guard !editing, has(key), let f = file(key), let sp = decode(f), !sp.frames.isEmpty, let path else { return }
        edFrames = sp
        let identity = FrameEdit(seq: Array(0..<sp.frames.count), start: 0, end: sp.frames.count - 1, adj: Array(repeating: FrameEdit.plain, count: sp.frames.count))
        let e = app.frameEdit(path, key)
        let valid = e.map { $0.seq.allSatisfy { $0 < sp.frames.count } } ?? false
        edOriginal = valid ? e! : identity
        edSeq = edOriginal.seq; edStart = edOriginal.start; edEnd = edOriginal.end; edSel = min(edStart, edSeq.count - 1)
        edAdj = edSeq.indices.map { edOriginal.adjustment($0) }
        editing = true
        undoStack = []; redoStack = []; refreshUndo()
        // Everything of the usual settings leaves the viewer: only the picture and its timeline stay.
        edSpeed0 = speeds[key] ?? 1; speedSteps.value = edSpeed0
        let settings: [NSView] = [sizeBar, moveButton, groupChip, barToggle, tabChips[0], tabChips[1], tabChips[2], strip, symStrip, symPrev, symNext,
                                  scaleLabel, scaleSlider, scaleValue, bubbleReset, flipChip, animPrev, animNext, allChip, bubbleState, facingLabel, compass, syncButton, actionsButton, revertButton, onionToggle, speedSteps, offsetBar, stripPrev, stripNext]
        edHidden = settings.map { ($0, $0.isHidden) }
        settings.forEach { $0.isHidden = true }
        canvas.isHidden = true; frameLine.isHidden = true; barTag.isHidden = true; dialLayer.isHidden = true; guideLayer.isHidden = true
        spriteLayer.removeFromSuperlayer(); arena.insertSublayer(spriteLayer, below: flash)
        ghostLayers.values.forEach { $0.isHidden = true }
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, undoButton, redoButton, pictureReadout, playsReadout].forEach { $0.isHidden = false }
        makeHandles()
        window?.makeFirstResponder(self)
        stripPrev.onTap = { [weak self] in self?.stepFrame(-1) }   // the same arrows as the variation strip, now stepping through the frames
        stripNext.onTap = { [weak self] in self?.stepFrame(1) }
        prevBuddy.tip = Tips.backFrames; stripPrev.tip = Tips.prevFrame; stripNext.tip = Tips.nextFrame
        prevBuddy.onTap = { [weak self] in self?.leaveEditor() }   // the arrow at the top left goes back
        prevBuddy.setAccessibilityLabel("Back"); prevBuddy.isHidden = false; nextBuddy.isHidden = true
        nameLabel.secondary = ""; nameLabel.tip = nil
        nameLabel.stringValue = (key.hasPrefix("x:") ? String(key.dropFirst(2)) : (Self.moodNames[key] ?? key)).uppercased()
        reloadTimeline(); showSelected(); refreshSave()
        needsLayout = true
    }

    /// Back to the settings. With unsaved picture edits it asks first.
    private func leaveEditor() {
        guard editing else { return }
        if edDirty {
            let a = NSAlert()
            a.messageText = "Save your changes to these frames?"
            a.informativeText = "This animation's pictures were edited and not saved yet."
            a.addButton(withTitle: "Save"); a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: performSaveFrames()
            case .alertSecondButtonReturn: speeds[key] = edSpeed0
            default: return
            }
        }
        closeEditor()
    }

    private func closeEditor() {
        stopPlay()
        editing = false
        for (v, was) in edHidden { v.isHidden = was }
        edHidden = []
        canvas.isHidden = false; frameLine.isHidden = false; barTag.isHidden = false; dialLayer.isHidden = false; guideLayer.isHidden = false; rebuildGuides()
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, pictureReadout, playsReadout, scaleChip].forEach { $0.isHidden = true }
        edHandles.forEach { $0.removeFromSuperlayer() }; edHandles = []
        ghostLayers.values.forEach { $0.isHidden = false }
        refreshUndoState()
        stripPrev.onTap = { [weak self] in self?.stepAnimation(-1) }
        stripNext.onTap = { [weak self] in self?.stepAnimation(1) }
        prevBuddy.tip = Tips.prevBuddy; stripPrev.tip = Tips.prevAnimation; stripNext.tip = Tips.nextAnimation
        prevBuddy.onTap = { [weak self] in self?.step(-1) }
        prevBuddy.setAccessibilityLabel("Previous Pokémon"); prevBuddy.isHidden = true; nextBuddy.isHidden = true
        paintArena()           // puts the picture back into the bar canvas
        show(key, message: nil)
        setTab(tab)
        refreshSave()
        needsLayout = true
    }

    private func performSaveFrames() {
        guard let path, let sp = edFrames else { return }
        let e = edCurrent
        let untouched = e.seq == Array(0..<sp.frames.count) && e.start == 0 && e.end == sp.frames.count - 1 && e.allPlain
        app.setFrameEdit(path: path, key: key, untouched ? nil : FrameEdit(seq: e.seq, start: e.start, end: e.end, adj: e.allPlain ? [] : e.adj))
        edOriginal = e
        let sv = speeds[key] ?? 1   // the speed set here is saved with the frames
        var all = app.defaults.dictionary(forKey: "animSpeeds") as? [String: [String: Double]] ?? [:]
        all[path, default: [:]][key] = sv == 1 ? nil : sv
        app.defaults.set(all, forKey: "animSpeeds")
        edSpeed0 = sv
        if path == app.spritePath { app.reloadSprite(); app.installPack(path) }   // the bar plays it at once
        app.integrateSmart(path, force: true)   // the walk's pictures changed: line the animations up again
    }

    private func reloadTimeline() {
        guard let sp = edFrames else { return }
        frameStrip.set(edSeq.enumerated().map { (title: "\($0.element + 1)", key: "\($0.offset)", image: sp.frames[$0.element]) }, current: "\(edSel)")
        dimTimeline()
    }

    /// Pictures outside the played stretch are faint, the brackets sit on its edges, and the readout says what plays.
    private func dimTimeline() {
        frameStrip.setDimmed { k in (Int(k).map { $0 < self.edStart || $0 > self.edEnd } ?? false) }
        frameStrip.trim = (edStart, edEnd)
        refreshReadout()
    }

    /// Reset the selected picture's size and place (the pill, the chip, the tile menu and a double click all come here).
    private func resetPicture() {
        guard editing, edAdj.indices.contains(edSel), edAdj[edSel] != FrameEdit.plain else { return }
        stopPlay(); pushUndo(); edAdj[edSel] = FrameEdit.plain; showSelected(); refreshSave()
    }

    /// "Start here" / "Stop here" from a tile's menu: the bracket jumps to that picture.
    private func trimHere(_ i: Int, start: Bool) {
        guard editing, edSeq.indices.contains(i) else { return }
        let (s, e) = start ? (i, max(edEnd, i)) : (min(edStart, i), i)
        guard s != edStart || e != edEnd else { return }
        stopPlay(); pushUndo(); edStart = s; edEnd = e; dimTimeline(); refreshSave()
    }

    private func showFrameMenu(_ k: String, _ tile: FilmTile, _ e: NSEvent) {
        guard editing, let i = Int(k), edSeq.indices.contains(i) else { return }
        stopPlay(); edSel = i; frameStrip.select(k); showSelected()
        menuHolders = []
        let m = NSMenu(); m.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
            let h = MenuAction(run); menuHolders.append(h)
            let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""); it.target = h; it.isEnabled = enabled; m.addItem(it)
        }
        add("Copy picture") { [weak self] in self?.duplicateFrame() }
        add("Delete picture", enabled: edSeq.count > 1) { [weak self] in self?.deleteFrame() }
        add("Reset picture", enabled: edAdj[i] != FrameEdit.plain) { [weak self] in self?.resetPicture() }
        m.addItem(.separator())
        add("Start here", enabled: i != edStart) { [weak self] in self?.trimHere(i, start: true) }
        add("Stop here", enabled: i != edEnd) { [weak self] in self?.trimHere(i, start: false) }
        m.addItem(.separator())
        add("Help") { [weak tile] in if let tile, let t = tile.tipText(at: NSPoint(x: tile.bounds.midX, y: tile.bounds.midY)) { Tip.show(t, from: tile) } }
        NSMenu.popUpContextMenu(m, with: e, for: tile)
    }

    /// Under the timeline: "Picture 3 of 10" on the left, "Plays 1 to 10" on the right, and the size chip when the picture is not plain.
    private func refreshReadout() {
        guard editing, edSeq.indices.contains(edSel) else { return }
        pictureReadout.stringValue = "Picture \(edSel + 1) of \(edSeq.count)"
        playsReadout.stringValue = edStart == edEnd ? "Plays \(edStart + 1)" : "Plays \(edStart + 1) to \(edEnd + 1)"
        let a = edAdj.indices.contains(edSel) ? edAdj[edSel] : FrameEdit.plain
        let moved = a[1] != 0 || a[2] != 0, sized = a[0] != 1
        scaleChip.isHidden = !(sized || moved)
        scaleChip.text = sized ? "\(Int((a[0] * 100).rounded()))%" + (moved ? " moved" : "") : "moved"
        placeReadouts()
    }
    private func placeReadouts() {
        guard editing else { return }
        let y = topH + sceneH + 8 + rowH + 2, w = bounds.width
        let tw = ceil(pictureReadout.attributedStringValue.size().width) + 4
        pictureReadout.frame = NSRect(x: 4, y: y, width: tw, height: statusH)
        playsReadout.frame = NSRect(x: max(w - 4 - 200, tw + 8), y: y, width: min(200, max(w - tw - 16, 40)), height: statusH)
        scaleChip.frame = NSRect(x: 4 + tw + 8, y: y + 1, width: scaleChip.idealWidth, height: statusH - 2)
    }

    /// Four pixel squares on the picture's corners: dragging one scales the picture about its feet.
    private func makeHandles() {
        edHandles.forEach { $0.removeFromSuperlayer() }
        edHandles = (0..<4).map { _ in
            let h = CALayer(); h.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
            h.backgroundColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
            h.borderColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1).cgColor; h.borderWidth = 2
            arena.insertSublayer(h, below: flash); return h
        }
    }
    private func placeHandles() {
        guard editing, edHandles.count == 4 else { return }
        let r = spriteLayer.frame
        let pts = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, h) in edHandles.enumerated() { h.position = pts[i]; h.isHidden = playing }
        CATransaction.commit()
    }

    private func stepFrame(_ d: Int) {
        guard editing, !edSeq.isEmpty else { return }
        stopPlay()
        edSel = min(max(edSel + d, 0), edSeq.count - 1)
        frameStrip.select("\(edSel)"); showSelected()
    }

    // MARK: Staged undo (Cmd-Z), Revert, Reset to Auto

    private func lookSnap() -> LookSnap {
        var l = looks, d = dirtyLooks
        if anyEdit { l[key] = draftLook; d.insert(key) }
        return LookSnap(looks: l, dirty: d, custom: customStaged, auto: autoStaged, speeds: speeds, group: groupKeys)
    }
    /// Remembers the state before an edit (bounded to 50); a run of the same kind of edit within a second counts as one.
    private func pushLookUndo(_ kind: String) {
        let now = Date()
        if let p = lastPush, p.kind == kind, now.timeIntervalSince(p.at) < 1 { lastPush = (kind, now); return }
        lastPush = (kind, now)
        lookUndo.append(lookSnap()); if lookUndo.count > 50 { lookUndo.removeFirst() }
        lookRedo = []; refreshUndoState()
    }
    private func restoreLook(_ snap: LookSnap) {
        looks = snap.looks; dirtyLooks = snap.dirty; customStaged = snap.custom; autoStaged = snap.auto; speeds = snap.speeds; groupKeys = snap.group
        applyLook(looks[key] ?? baseLook(for: key))
        spriteLayer.speed = paused ? 0 : Float(speeds[key] ?? 1); speedSteps.value = speeds[key] ?? 1
        show(key, message: nil, from: 0)
        fit(); refreshSave(); refreshUndoState()
    }
    private func undoLooks() {
        guard let snap = lookUndo.popLast() else { note("Nothing to undo."); return }
        lookRedo.append(lookSnap()); lastPush = nil; restoreLook(snap); note("Undid the last change. Shift-⌘Z redoes it.")
    }
    private func redoLooks() {
        guard let snap = lookRedo.popLast() else { note("Nothing to redo."); return }
        lookUndo.append(lookSnap()); lastPush = nil; restoreLook(snap); note("Redid the change.")
    }
    /// Throws the unsaved edits of this buddy away.
    private func revert() {
        loadSpeeds(); loadBarSettings()
        facingChanged = false
        show(key, message: nil); fit(); refreshSave()
        note("Reverted: back to what is saved.")
    }
    private func revertTapped() {
        guard hasUnsaved else { note("Nothing to revert: there are no unsaved changes."); return }
        let snap = lookSnap(), sp = speeds
        revert()
        note("Reverted: back to what is saved.", undo: { [weak self] in
            guard let self else { return }
            self.speeds = sp; self.restoreLook(snap); self.note("Brought your edits back.")
        })
    }

    /// Reruns the app's own fit (the engine Sync uses) for these animations; staged until Save, undoable.
    func resetToAuto(_ keys: Set<String>) {
        guard let path, !keys.isEmpty, !editing, !priEditing else { return }
        pushLookUndo("auto")
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key) }
        var cur: [String: [Double]] = [:]
        for (k, l) in looks { cur[k] = [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx] }
        let bubble = [Double(app.walker.bubbleDX), Double(app.walker.bubbleDY), Double(app.walker.bubbleScale)]
        let wantWalk = keys.contains("walk")
        note("Re-syncing…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = self?.app.smartLooks(path, bubble: bubble, from: cur, refitWalk: wantWalk) ?? [:]
            DispatchQueue.main.async { self?.applyAuto(found, keys, path) }
        }
    }
    private func applyAuto(_ found: [String: [Double]], _ keys: Set<String>, _ p: String) {
        guard path == p else { return }
        var n = 0
        for k in keys {
            guard let v = found[k], v.count >= 6, has(k) else { continue }
            var l = looks[k] ?? baseLook(for: k)
            l.size = v[0]; l.offset = v[1]; if v.count > 7 { l.dx = v[7] }
            looks[k] = l; dirtyLooks.insert(k); autoStaged.insert(k); customStaged.remove(k); n += 1
        }
        if n > 0 { applyLook(looks[key] ?? baseLook(for: key)); show(key, message: nil); fit() }
        refreshSave()
        note(n > 0 ? "Re-synced \(n)" : (found.isEmpty ? "Nothing to sync: no animations could be measured" : "Already in sync: nothing changed"), undo: n > 0 ? { [weak self] in self?.undoLooks() } : nil)
    }

    // MARK: The unsaved-changes bar (not a dialog): Save | Revert | Keep editing

    private func askUnsaved(_ then: @escaping () -> Void) {
        guard hasUnsaved else { then(); return }
        pendingLeave = then
        buildUnsavedBar()
        unsavedBar.isHidden = false
        addSubview(unsavedBar, positioned: .above, relativeTo: nil)
        needsLayout = true
    }
    private func buildUnsavedBar() {
        unsavedBar.subviews.forEach { $0.removeFromSuperview() }
        let t = NSTextField(labelWithString: "Unsaved changes"); t.font = .monospacedSystemFont(ofSize: 11, weight: .heavy); t.textColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        t.frame = NSRect(x: 12, y: 14, width: 130, height: 16); unsavedBar.addSubview(t)
        func chip(_ title: String, _ x: CGFloat, _ w: CGFloat, _ f: @escaping () -> Void) {
            let b = PixelButton(title: title); b.frame = NSRect(x: x, y: 8, width: w, height: 28); b.onTap = f; unsavedBar.addSubview(b)
        }
        chip("SAVE", 150, 64) { [weak self] in self?.finishUnsaved { $0.performSave() } }
        chip("REVERT", 220, 76) { [weak self] in self?.finishUnsaved { $0.revert() } }
        chip("KEEP EDITING", 302, 118) { [weak self] in self?.dismissUnsavedBar() }
    }
    private func finishUnsaved(_ act: (StageView) -> Void) {
        act(self)
        let go = pendingLeave; pendingLeave = nil
        unsavedBar.isHidden = true
        go?()
    }
    private func dismissUnsavedBar() { pendingLeave = nil; unsavedBar.isHidden = true }
    private func layoutUnsavedBar(_ w: CGFloat, top: CGFloat) { unsavedBar.frame = NSRect(x: 0, y: top, width: w, height: rowH) }
    /// The window asks to close: with unsaved edits the bar shows instead and the window stays.
    func requestClose() -> Bool {
        guard hasUnsaved else { return true }
        askUnsaved { [weak self] in self?.window?.close() }
        return false
    }

    // MARK: Actions menu

    /// The Actions menu's rows for the current state. Items that cannot apply are left out (never greyed). `nil` = a divider.
    func actionItems() -> [ActionItem?] {
        var groups: [[ActionItem]] = []
        var g1: [ActionItem] = []
        if app.canUndoResync {
            let n = app.resyncBackupCount
            g1.append(ActionItem(id: "undo", icon: "arrow.uturn.backward", title: "Undo re-sync (\(n))", tip: Tips.undoResync, shortcut: nil, toggle: nil) { [weak self] _ in
                guard let self else { return }
                let n = self.app.undoResync(); self.note(n > 0 ? "Put back \(n) buddies" : "Nothing to undo")
            })
        }
        g1.append(ActionItem(id: "resyncAll", icon: "arrow.triangle.2.circlepath.circle", title: "Re-sync all buddies…", tip: Tips.resyncAll, shortcut: nil, toggle: nil) { [weak self] _ in self?.askResyncAll() })
        groups.append(g1)
        var g3: [ActionItem] = []
        if tab == 1 && !priEditing { g3.append(ActionItem(id: "priority", icon: "list.number", title: "Edit priority…", tip: Tips.editPriority, shortcut: nil, toggle: nil) { [weak self] _ in self?.enterPriority() }) }
        groups.append(g3)
        var out: [ActionItem?] = []
        for g in groups where !g.isEmpty { if !out.isEmpty { out.append(nil) }; out += g.map { Optional($0) } }
        return out
    }

    private func showActions() {
        if let p = actionsPop, p.isShown { p.close(); return }
        let view = ActionsMenuView(items: actionItems())
        view.reload = { [weak self, weak view] in view?.items = self?.actionItems() ?? [] }
        view.finish = { [weak self] in self?.actionsPop?.close() }
        let vc = NSViewController(); vc.view = view
        let pop = NSPopover()
        pop.contentViewController = vc; pop.behavior = .transient; pop.animates = false
        pop.appearance = Theme.light
        actionsPop = pop
        let edge: NSRectEdge = actionsButton.isFlipped ? .minY : .maxY   // opens upward from the footer, so it never covers the tool row
        pop.show(relativeTo: actionsButton.bounds, of: actionsButton, preferredEdge: edge)
        view.window?.makeFirstResponder(view)
    }
    /// "Re-sync all buddies…": a short choice on the bar over the tool row (not a dialog), then the run with progress and Stop on the status line.
    private func askResyncAll() {
        guard !app.resyncRunning else { note("Already running"); return }
        askUnsaved { [weak self] in
            guard let self else { return }
            self.showChoiceBar("Re-sync all buddies", [("KEEP MY EDITS", { [weak self] in self?.resyncAll(.autoOnly) }), ("INCLUDE MY EDITS", { [weak self] in self?.resyncAll(.everything) })])
        }
    }
    private func showChoiceBar(_ title: String, _ options: [(String, () -> Void)]) {
        pendingLeave = nil
        unsavedBar.subviews.forEach { $0.removeFromSuperview() }
        let t = NSTextField(labelWithString: title); t.font = .monospacedSystemFont(ofSize: 11, weight: .heavy); t.textColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        t.frame = NSRect(x: 12, y: 14, width: 150, height: 16); unsavedBar.addSubview(t)
        var x: CGFloat = 170
        for (label, run) in options {
            let w = CGFloat(label.count) * 8 + 24
            let b = PixelButton(title: label); b.frame = NSRect(x: x, y: 8, width: w, height: 28)
            b.onTap = { [weak self] in self?.unsavedBar.isHidden = true; run() }
            unsavedBar.addSubview(b); x += w + 6
        }
        let c = PixelButton(title: "CANCEL"); c.frame = NSRect(x: x, y: 8, width: 72, height: 28); c.onTap = { [weak self] in self?.dismissUnsavedBar() }; unsavedBar.addSubview(c)
        unsavedBar.isHidden = false
        addSubview(unsavedBar, positioned: .above, relativeTo: nil)
        needsLayout = true
    }
    /// Runs the re-sync of every buddy: progress and Stop on the status line, a result with Undo when it ends.
    private func resyncAll(_ scope: ResyncScope) {
        guard !app.resyncRunning else { note("Already running"); return }
        attachResync()
        let paths = app.allPackPaths()
        guard !paths.isEmpty else { note("Nothing to sync: no buddy has animations"); return }
        refreshSyncButton()
        app.runResync(paths, scope) { [weak self] r in
            guard let self else { return }
            self.refreshSyncButton(); self.refreshStatusAction()
            if r.done == 0 { self.note(r.cancelled ? "Stopped before any buddy was done" : "Nothing could be measured, so nothing changed"); return }
            let text = r.cancelled ? "Stopped after \(r.done) of \(r.total)" : "Re-synced \(r.done) buddies" + (r.skipped > 0 ? ", \(r.skipped) skipped" : "")
            self.note(text, undo: { [weak self] in
                guard let self else { return }
                let n = self.app.undoResync(); self.note(n > 0 ? "Put back \(n) buddies" : "Nothing to undo")
            })
        }
        refreshStatusAction()
    }
    /// Progress lines of a running re-sync (also one started from Settings) show on the status line with a Stop link.
    func attachResync() {
        app.resyncStatus = { [weak self] msg in
            guard let self, self.app.resyncRunning else { return }
            self.noteTimer?.cancel(); self.typer?.invalidate(); self.typer = nil
            self.toastAction = nil; self.dialogue.text = msg; self.refreshStatusAction(); self.refreshSyncButton()
        }
    }

    // MARK: Hover preview: a tile plays its animation while the pointer rests on it (a chain of one-shot timers, only while hovering)

    private func hoverPlay(_ k: String, _ on: Bool) {
        hoverWork?.cancel(); hoverWork = nil
        if let old = hoverKey { strip.setPlayImage(old, nil) }
        hoverKey = nil; hoverSprite = nil
        guard on, tab == 0, !editing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let f = file(k) else { return }
        hoverKey = k
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.hoverKey == k, let sp = self.decode(f), sp.frames.count > 1 else { return }
            self.hoverSprite = sp; self.hoverIdx = 0; self.hoverTick()
        }
        hoverWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
    private func hoverTick() {
        guard let k = hoverKey, let sp = hoverSprite, !sp.frames.isEmpty else { return }
        let i = hoverIdx % sp.frames.count
        strip.setPlayImage(k, sp.frames[i])
        let d = max(i < sp.delays.count ? sp.delays[i] : 0.1, 0.04)
        hoverIdx += 1
        let w = DispatchWorkItem { [weak self] in self?.hoverTick() }
        hoverWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: w)
    }

    // MARK: First-run tour (three coach marks)

    private static let tourSteps = [
        "Drag the buddy to place it. Pinch or scroll over it to resize. Double-click it to go back to Auto.",
        "Click animations to edit them. Cmd-click or Shift-click to edit several. Right-click one for its frames.",
        "Save keeps your changes (⌘S), Revert drops them. The Re-sync button refits looks.",
    ]
    func startTour() { tourStep = 0; showTourStep() }
    /// The ? button, the ? key, Actions > Show the tour and Settings > Help: starts the tour from the Buddy tab without touching saved data.
    func replayTour() {
        guard !editing, !priEditing else { note("Leave the editor first, then replay the tour."); return }
        tourReplay = true
        if tab != 0 { setTab(0) }
        startTour()
    }
    private func showTourStep() {
        guard tourStep >= 0, tourStep < Self.tourSteps.count else { endTour(); return }
        tourText.stringValue = "\(tourStep + 1)/3  " + Self.tourSteps[tourStep]
        tourNext.title = tourStep == Self.tourSteps.count - 1 ? "GOT IT" : "NEXT"
        tourCard.isHidden = false; tourSkip.isHidden = false
        addSubview(tourCard, positioned: .above, relativeTo: nil)
        needsLayout = true
    }
    private func tourAdvance() { tourStep += 1; showTourStep() }
    private func endTour() {
        tourStep = -1; tourCard.isHidden = true; tourSkip.isHidden = true
        if !tourReplay { UserDefaults.standard.set(1, forKey: "seenStudioTour") }
        tourReplay = false
    }
    private func layoutTour(_ w: CGFloat) {
        guard tourStep >= 0 else { return }
        let h: CGFloat = 62, cw = w - 40
        let y: CGFloat = [topH + 50, topH + groundTop - h - 8, topH + sceneH - h - 8][min(tourStep, 2)]
        tourCard.frame = NSRect(x: 20, y: y, width: cw, height: h)
        tourText.frame = NSRect(x: 12, y: 8, width: cw - 24 - 84 - 58, height: h - 16)
        tourNext.frame = NSRect(x: cw - 12 - 76, y: (h - 28) / 2, width: 76, height: 28)
        tourSkip.frame = NSRect(x: cw - 12 - 76 - 6 - 52, y: (h - 28) / 2, width: 52, height: 28)
    }

    // MARK: Move (drag the buddy)

    /// Freezes the buddy on its first picture so it can be dragged up / down (its height) and left / right; it stays until resumed.
    private func enterMove(silent: Bool = false) {
        guard !editing, !priEditing, tab == 0, let pic = curPicture else { return }
        moveMode = true; moveButton.isOn = true
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.removeAnimation(forKey: "frames")
        spriteLayer.contents = pic.frames.first
        CATransaction.commit()
        if !silent { say("Every animation is frozen: drag \(buddyName.uppercased()) where it should stand, then pick the next one. Press MOVE again to play.") }
    }

    private func exitMove() {
        guard moveMode else { return }
        moveMode = false; moveButton.isOn = false; moveDrag = nil
        if let pic = curPicture, let a = frameAnimation(for: pic) { spriteLayer.add(a, forKey: "frames") }
    }

    // MARK: Edit priority

    private func priorityRows() -> [String: PriorityStack.Row] {
        func imgs(_ n: String) -> [CGImage] { Bubble.named(n).map { [$0.frame, $0.glyph].compactMap { $0 } } ?? [] }
        return [
            "claude": .init(key: "claude", title: "Claude Code", caption: "spark bubble while it works", images: imgs("spark"), symbol: nil),
            "build": .init(key: "build", title: "Builds", caption: "hammer while a build runs", images: [], symbol: "hammer.fill"),
            "focus": .init(key: "focus", title: "Focus timer", caption: "hourglass while you focus", images: imgs("hourglass"), symbol: nil),
            "music": .init(key: "music", title: "Music", caption: "notes while a song plays", images: imgs("note"), symbol: nil),
        ]
    }

    private func enterPriority() {
        if moveMode { exitMove() }
        guard !editing, !priEditing else { return }
        priOriginal = Walker.savedPriority(); priOrder = priOriginal
        priEditing = true
        let keep: [NSView] = [prevBuddy, nameLabel, saveButton, priStack, priReset, dialogue]
        priHiddenViews = subviews.filter { v in !v.isHidden && !keep.contains(where: { $0 === v }) }
        priHiddenViews.forEach { $0.isHidden = true }
        priHiddenLayers = [canvas, frameLine, dialLayer, guideLayer, spriteLayer, bubbleLayer].filter { !$0.isHidden }
        priHiddenLayers.forEach { $0.isHidden = true }
        priStack.rows = priorityRows(); priStack.order = priOrder.map { $0.rawValue }
        [priStack, priReset].forEach { $0.isHidden = false }
        say(priNote.stringValue)
        prevBuddy.tip = Tips.backPriority
        prevBuddy.onTap = { [weak self] in self?.leavePriority() }
        prevBuddy.setAccessibilityLabel("Back"); prevBuddy.isHidden = false
        nameLabel.secondary = ""; nameLabel.tip = nil
        nameLabel.stringValue = "PRIORITY"
        refreshSave(); needsLayout = true
    }

    private func leavePriority() {
        guard priEditing else { return }
        if priOrder != priOriginal {
            let a = NSAlert()
            a.messageText = "Save your changes to the priority?"
            a.informativeText = "The order of the reactions was changed and not saved yet."
            a.addButton(withTitle: "Save"); a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: app.setReactionPriority(priOrder); priOriginal = priOrder; note("Priority saved")
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        closePriority()
    }

    private func closePriority() {
        priEditing = false
        [priStack, priReset].forEach { $0.isHidden = true }
        priHiddenViews.forEach { $0.isHidden = false }; priHiddenViews = []
        priHiddenLayers.forEach { $0.isHidden = false }; priHiddenLayers = []
        prevBuddy.tip = Tips.prevBuddy
        prevBuddy.onTap = { [weak self] in self?.step(-1) }
        prevBuddy.setAccessibilityLabel("Previous Pokémon"); prevBuddy.isHidden = true
        nameLabel.stringValue = buddyName
        setTab(tab)
        refreshSave(); needsLayout = true
    }

    private func snap() -> FrameSnap { FrameSnap(seq: edSeq, adj: edAdj, start: edStart, end: edEnd, sel: edSel) }
    private func restore(_ f: FrameSnap) {
        edSeq = f.seq; edAdj = f.adj; edStart = f.start; edEnd = f.end; edSel = min(f.sel, f.seq.count - 1)
        reloadTimeline(); showSelected(); refreshSave(); refreshUndo()
    }
    private func pushUndo() { undoStack.append(snap()); if undoStack.count > 100 { undoStack.removeFirst() }; redoStack = []; refreshUndo() }
    private func undoEdit() { guard editing, let f = undoStack.popLast() else { return }; stopPlay(); redoStack.append(snap()); restore(f) }
    private func redoEdit() { guard editing, let f = redoStack.popLast() else { return }; stopPlay(); undoStack.append(snap()); restore(f) }
    private func refreshUndo() { undoButton.dim = undoStack.isEmpty; redoButton.dim = redoStack.isEmpty; undoButton.tip = undoStack.isEmpty ? Tips.nothingToUndo : Tips.undo; redoButton.tip = redoStack.isEmpty ? Tips.nothingToRedo : Tips.redo }
    /// Undo / redo of staged edits (Buddy and Bubble tabs) or of frame edits (the frame editor): one pair, one place.
    private func refreshUndoState() {
        if editing { refreshUndo(); return }
        undoButton.dim = lookUndo.isEmpty; redoButton.dim = lookRedo.isEmpty
        undoButton.tip = lookUndo.isEmpty ? Tips.nothingToUndo : Tips.undo; redoButton.tip = lookRedo.isEmpty ? Tips.nothingToRedo : Tips.redo
    }

    private func duplicateFrame() {
        guard editing, edSeq.indices.contains(edSel) else { return }
        stopPlay(); pushUndo()
        edSeq.insert(edSeq[edSel], at: edSel + 1); edAdj.insert(edAdj[edSel], at: edSel + 1)
        if edSel < edStart { edStart += 1; edEnd += 1 } else if edSel <= edEnd { edEnd += 1 }
        edSel += 1
        reloadTimeline(); showSelected(); refreshSave()
    }

    private func deleteFrame() {
        guard editing, edSeq.count > 1, edSeq.indices.contains(edSel) else { return }
        stopPlay(); pushUndo()
        edSeq.remove(at: edSel); edAdj.remove(at: edSel)
        if edSel < edStart { edStart -= 1; edEnd -= 1 } else if edSel <= edEnd { edEnd = max(edEnd - 1, edStart) }
        edStart = min(max(edStart, 0), edSeq.count - 1); edEnd = min(max(edEnd, edStart), edSeq.count - 1)
        edSel = min(edSel, edSeq.count - 1)
        reloadTimeline(); showSelected(); refreshSave()
    }

    /// The stage shows only the picture chosen in the timeline, with its own size and position (draggable); nothing plays until PLAY.
    private func showSelected() {
        guard editing, let sp = edFrames, edSeq.indices.contains(edSel) else { return }
        let a = edAdj[edSel]
        let f = sp.frames[edSeq[edSel]]
        let h: CGFloat = min(170, floorY - 50), base = h / CGFloat(f.height)
        let w = CGFloat(f.width) * base
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.removeAllAnimations()
        spriteLayer.speed = Float(speeds[key] ?? 1); spriteLayer.contentsScale = 1; spriteLayer.magnificationFilter = .nearest
        spriteLayer.contents = f
        let s = CGFloat(a[0])
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: w * s, height: h * s)
        spriteLayer.position = CGPoint(x: arena.bounds.width / 2 + CGFloat(a[1]) * w, y: floorY + 24 - h * s / 2 - CGFloat(a[2]) * h)
        spriteLayer.transform = CATransform3DIdentity
        CATransaction.commit()
        playButton.symbol = "play.fill"
        placeHandles(); refreshReadout(); delButton.dim = edSeq.count <= 1
    }

    private func placeEditedSprite() { if !playing { showSelected() } }

    /// Plays the animation from the start bracket to the stop bracket (pictures with their own sizes and positions) until stopped.
    private func startPlay() {
        guard editing, let sp = edFrames, edCurrent.range != nil else { return }
        let shown = edCurrent.apply(to: sp)
        guard let f = shown.frames.first else { return }
        playing = true
        playButton.symbol = "pause.fill"
        edHandles.forEach { $0.isHidden = true }; scaleChip.isHidden = true
        let h: CGFloat = min(170, floorY - 50), base = h / CGFloat(f.height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.removeAllAnimations()
        spriteLayer.speed = Float(speeds[key] ?? 1)   // exactly the speed the main viewer plays this variation at
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: CGFloat(f.width) * base, height: h)
        spriteLayer.position = CGPoint(x: arena.bounds.width / 2, y: floorY + 24 - h / 2)
        spriteLayer.contents = f
        CATransaction.commit()
        if let a = frameAnimation(for: shown) { spriteLayer.add(a, forKey: "frames") }
        playMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in   // a click anywhere else stops it
            guard let self else { return e }
            if !self.playButton.bounds.contains(self.playButton.convert(e.locationInWindow, from: nil)) { self.stopPlay() }
            return e
        }
    }

    private func stopPlay() {
        if let m = playMonitor { NSEvent.removeMonitor(m); playMonitor = nil }
        guard playing else { return }
        playing = false
        showSelected()
    }

    /// The save button shows the floppy (faint when nothing is unsaved); a progress circle and a tick play while saving.
    private var savingNow = false
    /// Something was changed in the studio and not saved yet (in the frame editor: the picture edits of that animation).
    var hasUnsaved: Bool {
        if priEditing { return priOrder != priOriginal }
        if editing { return edDirty }
        let speedsDraft = speeds.filter { $0.value != 1 }
        return anyEdit || !dirtyLooks.isEmpty || eventDraft != app.eventChoices(for: path) || speedsDraft != app.animationSpeeds(for: path).filter { $0.value != 1 }
    }
    /// Asks what to do with unsaved changes; false = stay.
    func confirmLeave() -> Bool {
        guard hasUnsaved else { return true }
        let a = NSAlert()
        a.messageText = "Save your changes?"
        a.informativeText = "You changed \(buddyName) and have not saved it to the menu bar yet."
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: performSave(); return true
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    private func refreshSave() {
        guard !savingNow else { return }
        groupSync()
        if sizeChanged || offsetChanged || shiftChanged || facingChanged { customStaged.insert(key); autoStaged.remove(key) }   // a bubble edit does not make the buddy Custom
        let dirty = hasUnsaved
        saveButton.icon = PixelButton.floppy
        saveButton.dim = !dirty
        saveButton.dot = dirty
        revertButton.isHidden = !dirty || editing || priEditing
        revertButton.tip = Tips.revert
        saveButton.tip = dirty ? Tips.save : Tips.saveClean
        refreshMarks(); refreshBubbleChrome()
    }

    private func reloadCaches() {
        savedCache = app.variantLooks(for: path)
        autoCache = app.autoRecord(path ?? "")
        userSizedCache = path.map { app.isUserSized($0) } ?? false
    }
    /// Auto = the app fitted it (saved look equals what it wrote); Custom = changed by hand.
    private func isCustom(_ k: String) -> Bool {
        if autoStaged.contains(k) { return false }
        if customStaged.contains(k) { return true }
        if k == "walk", userSizedCache { return true }
        guard let saved = savedCache[k], saved.count > 1 else { return false }
        guard let rec = autoCache[k], rec.count > 1 else { return true }
        func sh(_ a: [Double]) -> Double { a.count > 7 ? a[7] : 0 }
        return !(abs(saved[0] - rec[0]) < 0.06 && abs(saved[1] - rec[1]) < 0.06 && abs(sh(saved) - sh(rec)) < 0.002)
    }
    private func refreshMarks() {
        var dirty = dirtyLooks; if anyEdit { dirty.insert(key) }
        var custom = Set<String>()
        for k in strip.keys where isCustom(k) { custom.insert(k) }
        strip.setMarks(custom: custom, dirty: dirty)
        sizeBar.state = tab == 0 && !editing ? (isCustom(key) ? "CUSTOM" : "AUTO") : nil
        refreshStatusAction()
    }
    private func refreshStatusAction() {
        if let t = toastAction { dialogue.action = t.title; dialogue.onAction = t.run; return }
        if app.resyncRunning { dialogue.action = "Stop"; dialogue.onAction = { [weak self] in self?.resyncCommand() }; return }
        dialogue.action = nil; dialogue.onAction = nil
    }

    /// The one Re-sync command (the footer button). Animations selected on purpose (several: Cmd / Shift-click, Cmd-A) are refitted exactly, Custom ones
    /// included; with nothing selected on purpose the whole buddy is refitted and animations you made Custom by hand are kept. Staged until Save, with Undo.
    private func resyncCommand() {
        if app.resyncRunning { app.cancelResync(); note("Stopping after this buddy…"); return }
        guard path != nil, !editing, !priEditing else { return }
        let all = strip.keys
        if all.count <= 1 { note("Nothing to sync: one animation"); return }
        if groupKeys.count > 1 { resetToAuto(groupKeys); return }
        let keep = Set(all.filter { !isCustom($0) })
        if keep.isEmpty { note("Everything here is custom: select animations to refit them"); return }
        resetToAuto(keep)
    }
    private func refreshSyncButton() {
        if app.resyncRunning { syncButton.symbol = "stop.fill"; syncButton.tip = Tips.stopResync; syncButton.setAccessibilityLabel("Stop re-sync"); return }
        syncButton.symbol = "arrow.triangle.2.circlepath"; syncButton.setAccessibilityLabel("Re-sync")
        syncButton.tip = groupKeys.count > 1 ? Tips.resyncSelected(groupKeys.count) : Tips.resyncBuddy
    }

    /// A re-sync stored new looks for this buddy: show them (what was staged here is gone).
    func resynced(_ p: String) {
        guard path == p else { return }
        dirtyLooks = []
        loadBarSettings(); show(key, message: nil); fit(); refreshSave()
    }

    /// Sizes and feet of every animation are matched to the walk's first picture, then the studio shows the new values (staged; used by the self-test).
    private func syncSmart(wait: Bool = false) {
        guard let path else { return }
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key) }   // what was just edited on this one is not lost
        note("Measuring every animation…")
        let apply: ([String: [Double]]) -> Void = { [weak self] found in
            guard let self, self.path == path else { return }
            for (k, v) in found where v.count >= 6 {   // staged only: the floppy lights up, Save stores them (and the bar changes then)
                var l = self.looks[k] ?? self.baseLook(for: k)
                l.size = v[0]; l.offset = v[1]; if v.count > 7 { l.dx = v[7] }
                self.looks[k] = l; self.dirtyLooks.insert(k)
            }
            let n = found.count
            if n > 0 { self.applyLook(self.looks[self.key] ?? self.baseLook(for: self.key)); self.show(self.key, message: nil); self.fit() }
            self.refreshSave()
            let tweaked = found.keys.filter { self.app.fitFlag(path, $0) ?? false }.count
            self.note(n > 0 ? "Matched the size, stand height and sideways place of \(n) animations to the walk" + (tweaked > 0 ? " (\(tweaked) at the largest size)" : "") + ". Press Save to keep it." : "Nothing to sync (a plain picture has no other animations).")
        }
        if wait { apply(app.smartLooks(path)) } else { app.smartLooksAsync(path, done: apply) }   // the self-test waits for it
    }

    @objc private func scaleMoved(_ sender: NSSlider) { applyScale(CGFloat((sender.doubleValue * 10).rounded() / 10)) }
    private func applyScale(_ v: CGFloat) {
        pushLookUndo("bscale")
        bubbleScale = v; scaleChanged = true; refreshSave()
        scaleSlider.doubleValue = Double(v); scaleValue.stringValue = String(format: "%.1f×", Double(v))
        let side = 16 * Self.bubbleK * v
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bubbleLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        for l in bubbleLayer.sublayers ?? [] { l.bounds = bubbleLayer.bounds; l.position = CGPoint(x: side / 2, y: side / 2) }
        placeBubble()
        CATransaction.commit()
    }


    private func paintArena() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        arena.sublayers = nil
        let w = arena.bounds.width, h = arena.bounds.height
        let sky = CAGradientLayer()   // striped sky, hard edges like the old scenes; its time of day follows the app's sleep window
        sky.frame = arena.bounds
        var cols: [CGColor] = [], locs: [NSNumber] = []
        let n = 9
        let phase = app.skyPhase()
        skyShown = phase
        for i in 0..<n {
            let f = CGFloat(i) / CGFloat(n), odd = i % 2 == 1
            let c: NSColor
            switch phase {
            case .day: c = NSColor(srgbRed: odd ? 0.40 : 0.46, green: (odd ? 0.68 : 0.74) - 0.08 * f, blue: 0.95, alpha: 1)
            case .dusk: c = odd ? NSColor(srgbRed: 0.90, green: 0.45 - 0.1 * f, blue: 0.27, alpha: 1) : NSColor(srgbRed: 0.95, green: 0.62 - 0.1 * f, blue: 0.32, alpha: 1)
            case .night: c = NSColor(srgbRed: (odd ? 0.10 : 0.13) + 0.04 * f, green: (odd ? 0.11 : 0.14) + 0.03 * f, blue: (odd ? 0.28 : 0.33) + 0.06 * f, alpha: 1)
            case .dawn: c = odd ? NSColor(srgbRed: 0.92, green: 0.55 + 0.1 * f, blue: 0.62, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.72 + 0.08 * f, blue: 0.66, alpha: 1)
            }
            cols += [c.cgColor, c.cgColor]; locs += [NSNumber(value: Double(f)), NSNumber(value: Double(f + 1 / CGFloat(n)))]
        }
        sky.colors = cols; sky.locations = locs
        sky.startPoint = CGPoint(x: 0.1, y: 0); sky.endPoint = CGPoint(x: 0.4, y: 1)
        arena.addSublayer(sky)
        if phase == .night {   // a few pixel stars and a crescent moon
            for i in 0..<14 {
                let l = CALayer(); let sz: CGFloat = i % 4 == 0 ? 3 : 2
                l.frame = CGRect(x: w * (0.06 + 0.88 * CGFloat((i * 37) % 100) / 100), y: (h - groundH) * 0.5 * CGFloat((i * 53) % 100) / 100 + 10, width: sz, height: sz)
                l.backgroundColor = NSColor(white: 1, alpha: 0.85).cgColor; arena.addSublayer(l)
            }
        }
        if phase != .dusk {
            let d: CGFloat = 20, body = CALayer()
            body.frame = CGRect(x: w * 0.66, y: phase == .dawn ? (h - groundH) * 0.42 : 18, width: d, height: d)
            body.cornerRadius = d / 2
            body.backgroundColor = (phase == .night ? NSColor(srgbRed: 0.96, green: 0.95, blue: 0.82, alpha: 1) : NSColor(srgbRed: 1, green: 0.93, blue: 0.55, alpha: 1)).cgColor
            arena.addSublayer(body)
            if phase == .night { let bite = CALayer(); bite.frame = body.frame.offsetBy(dx: 6, dy: -3); bite.cornerRadius = d / 2; bite.backgroundColor = NSColor(srgbRed: 0.14, green: 0.16, blue: 0.38, alpha: 1).cgColor; arena.addSublayer(bite) }
        }
        let ground = CALayer()
        ground.frame = CGRect(x: 0, y: h - groundH, width: w, height: groundH)
        ground.backgroundColor = NSColor(srgbRed: 0.45, green: 0.30, blue: 0.22, alpha: 0.55).cgColor
        arena.addSublayer(ground)
        let cx = w * 0.5, cy = floorY, pw = w * Self.diskFrac, ph = pw * 0.30
        func e(_ dy: CGFloat, _ k: CGFloat, _ c: NSColor) {
            let l = CAShapeLayer()
            l.path = CGPath(ellipseIn: CGRect(x: cx - pw * k / 2, y: cy + dy - ph * k / 2, width: pw * k, height: ph * k), transform: nil)
            l.fillColor = c.cgColor; arena.addSublayer(l)
        }
        e(6, 1, NSColor(srgbRed: 0.28, green: 0.38, blue: 0.22, alpha: 1))
        e(0, 1, NSColor(srgbRed: 0.93, green: 0.95, blue: 0.80, alpha: 1))
        e(0, 0.92, NSColor(srgbRed: 0.45, green: 0.68, blue: 0.30, alpha: 1))
        e(-1, 0.7, NSColor(srgbRed: 0.55, green: 0.78, blue: 0.36, alpha: 1))
        installDial()
        // The menu bar canvas: a glass strip standing on the platform, exactly the part of the screen the buddy's window shows (the bar's
        // height plus the two points it reaches below), at the one scale everything in the picture uses. What is cut off here is cut off there.
        let k = Self.bubbleK, ch = barPt * k
        // The box spans the platform disk's width and runs down to the disk's bottom (the buddy may overlap what lies below the bar); the
        // buddy's feet and the 1:1 scale stay tied to the bar's own bottom edge, marked by the thin line inside.
        let dw = w * Self.diskFrac, diskBottom = floorY + 6 + dw * 0.30 / 2
        canvas.sublayers = nil
        canvas.removeFromSuperlayer()
        canvas.frame = CGRect(x: (w - dw) / 2, y: floorY + 8 - ch, width: dw, height: diskBottom - (floorY + 8 - ch))
        canvas.cornerRadius = 6
        arena.addSublayer(canvas)
        spriteLayer.removeFromSuperlayer(); bubbleLayer.removeFromSuperlayer()
        canvas.addSublayer(spriteLayer); canvas.addSublayer(bubbleLayer)
        bubbleLayer.isHidden = tab != 1
        if priEditing { canvas.isHidden = true }
        if editing { canvas.isHidden = true; arena.addSublayer(spriteLayer) }   // the frame editor keeps the picture on the stage itself
        let edge = CALayer()   // where the menu bar really ends: a dashed warm line with a soft glow and a small tag, only with the window guide on
        let ey = (barPt - 2) * k
        edge.frame = CGRect(x: 0, y: ey - 8, width: canvas.bounds.width, height: 16)
        let line = CAShapeLayer()
        let lp = CGMutablePath(); lp.move(to: CGPoint(x: 6, y: 8)); lp.addLine(to: CGPoint(x: canvas.bounds.width - 6, y: 8))
        line.path = lp; line.strokeColor = NSColor(srgbRed: 1, green: 0.88, blue: 0.45, alpha: 0.95).cgColor; line.lineWidth = 1.5
        line.lineDashPattern = [6, 4]; line.lineCap = .round
        line.shadowColor = NSColor(srgbRed: 1, green: 0.8, blue: 0.2, alpha: 1).cgColor; line.shadowOpacity = 0.8; line.shadowRadius = 3; line.shadowOffset = .zero
        edge.addSublayer(line)
        let etag = CATextLayer(); etag.string = "MENU BAR ENDS"; etag.fontSize = 8; etag.font = NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy)
        etag.foregroundColor = NSColor(srgbRed: 1, green: 0.92, blue: 0.6, alpha: 1).cgColor; etag.contentsScale = 2; etag.alignmentMode = .center
        etag.frame = CGRect(x: (canvas.bounds.width - 120) / 2, y: 12, width: 120, height: 10)   // centred, just under the dashes
        edge.addSublayer(etag)
        canvas.insertSublayer(edge, at: 0)   // under the buddy and the bubble: they may overlap the line
        barEdge = edge
        frameLine = CAShapeLayer()
        frameLine.path = CGPath(roundedRect: canvas.frame.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil)
        frameLine.strokeColor = NSColor(white: 1, alpha: 0.85).cgColor; frameLine.fillColor = nil; frameLine.lineWidth = 1.5; frameLine.lineDashPattern = [5, 3]
        arena.addSublayer(frameLine)
        if editing || priEditing { frameLine.isHidden = true }
        if editing { placeEditedSprite() }
        let tag = CATextLayer(); barTag = tag
        tag.string = "drag the bubble"; tag.alignmentMode = .right; tag.fontSize = 9; tag.font = NSFont.systemFont(ofSize: 9, weight: .bold)
        tag.foregroundColor = NSColor(white: 1, alpha: 0.9).cgColor; tag.contentsScale = 2
        tag.frame = CGRect(x: canvas.frame.maxX - 206, y: canvas.frame.minY - 13, width: 200, height: 12)
        applyBar(animated: false)
        arena.addSublayer(readout)
        arena.addSublayer(flash)
    }

    private func placeSprite() { fit() }

    // MARK: The turntable

    private static let dialVectors: [(CGFloat, CGFloat)] = [(0, 1), (0.7071, 0.7071), (1, 0), (0.7071, -0.7071), (0, -1), (-0.7071, -0.7071), (-1, 0), (-0.7071, 0.7071)]   // row -> direction on the rim (0 faces you)
    private var dialGeometry: (c: CGPoint, rx: CGFloat, ry: CGFloat) {
        let w = arena.bounds.width, pw = w * Self.diskFrac, ph = pw * 0.30
        return (CGPoint(x: w / 2, y: floorY), pw / 2 * 0.95, ph / 2 * 0.95)
    }
    private func dialPoint(_ r: Int) -> CGPoint {
        let g = dialGeometry, v = Self.dialVectors[r]
        return CGPoint(x: g.c.x + v.0 * g.rx, y: g.c.y + v.1 * g.ry)
    }

    /// (Re)builds the ring, a tick at every direction this animation has art for, and the knob on the one it faces.
    private func installDial() {
        dialLayer.sublayers = nil
        dialLayer.removeFromSuperlayer()
        dialLayer.frame = arena.bounds
        let g = dialGeometry
        let track = CAShapeLayer()
        track.path = CGPath(ellipseIn: CGRect(x: g.c.x - g.rx, y: g.c.y - g.ry, width: g.rx * 2, height: g.ry * 2), transform: nil)
        track.fillColor = nil; track.strokeColor = NSColor(srgbRed: 0.28, green: 0.38, blue: 0.22, alpha: ringHover || handleHover ? 0.9 : 0.55).cgColor
        track.lineWidth = 3; track.lineDashPattern = [3, 5]; track.lineCap = .square
        dialLayer.addSublayer(track); dialTrack = track
        // Direction of travel, drawn on the platform: a thin red arrow for forwards, a thin white needle opposite for backwards.
        let east = !Self.walksWest(facing)   // the left-hand directions walk west
        let sgn: CGFloat = east ? 1 : -1, ly = g.c.y, reach = g.rx * 0.86   // on the disk's own left-right axis, near the two points of the rim
        let fwd = CAShapeLayer(), fp = CGMutablePath()   // the forward arrow: the same slim solid point as the needle, in red
        fp.move(to: CGPoint(x: g.c.x + sgn * reach, y: ly)); fp.addLine(to: CGPoint(x: g.c.x + sgn * (reach - 14), y: ly - 3)); fp.addLine(to: CGPoint(x: g.c.x + sgn * (reach - 14), y: ly + 3)); fp.closeSubpath()
        fwd.path = fp; fwd.fillColor = ToggleControl.ballRed.cgColor
        dialLayer.addSublayer(fwd)
        let tip = CAShapeLayer(), tp = CGMutablePath()   // the needle: a slim white point
        tp.move(to: CGPoint(x: g.c.x - sgn * reach, y: ly)); tp.addLine(to: CGPoint(x: g.c.x - sgn * (reach - 14), y: ly - 3)); tp.addLine(to: CGPoint(x: g.c.x - sgn * (reach - 14), y: ly + 3)); tp.closeSubpath()
        tip.path = tp; tip.fillColor = NSColor.white.withAlphaComponent(0.95).cgColor
        dialLayer.addSublayer(tip)
        // Until the handle has been dragged once, FORWARD / BACK are written beside the two points.
        dialCaptions = []
        if !dialLearned {
            for (word, side) in [("FORWARD", sgn), ("BACK", -sgn)] as [(String, CGFloat)] {
                let t = CATextLayer(); t.string = word; t.fontSize = 7; t.font = NSFont.monospacedSystemFont(ofSize: 7, weight: .heavy); t.contentsScale = 2; t.alignmentMode = .center
                t.foregroundColor = NSColor.white.cgColor; t.shadowColor = NSColor.black.cgColor; t.shadowOpacity = 0.6; t.shadowRadius = 1; t.shadowOffset = .zero
                t.frame = CGRect(x: g.c.x + side * (reach - 7) - 25, y: ly + 7, width: 50, height: 9)
                dialLayer.addSublayer(t); dialCaptions.append(t)
            }
        }
        let shown = dialAvail.contains(facing) ? facing : 2   // an angle this animation lacks is drawn side-on, so the handle rests there
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1).cgColor
        dialTicks = [:]
        for r in dialAvail.sorted() where r != shown {   // the other stops: small dots, clearly not buttons
            let t = CALayer(); t.bounds = CGRect(x: 0, y: 0, width: 6, height: 6); t.position = dialPoint(r); t.cornerRadius = 3
            t.backgroundColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
            t.borderWidth = 1.5; t.borderColor = ink; t.opacity = dialDragging ? 1 : 0.6
            dialLayer.addSublayer(t); dialTicks[r] = t
        }
        // The handle: the size slider's thumb: a cream chamfered box (22 x 14, 2 pt ink rim) with a thin red bar across the middle. Never rotated.
        dialKnob.bounds = CGRect(x: 0, y: 0, width: 22, height: 14)
        dialKnob.contents = nil
        dialKnob.sublayers = nil
        dialKnob.shadowOpacity = 0
        func chamfer(_ r: CGRect, _ c: CGFloat) -> CGPath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: r.minX + c, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c)); p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c)); p.addLine(to: CGPoint(x: r.minX, y: r.minY + c)); p.closeSubpath()
            return p
        }
        let body = CAShapeLayer(); body.path = chamfer(dialKnob.bounds.insetBy(dx: 1, dy: 1), 3)
        body.fillColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
        body.strokeColor = ink; body.lineWidth = 2; body.lineJoin = .miter
        dialKnob.addSublayer(body)
        let bar = CALayer(); bar.frame = CGRect(x: 4, y: 6, width: 14, height: 2)
        bar.backgroundColor = Self.dialBarColor(bright: handleHover || dialDragging)
        dialKnob.addSublayer(bar); dialBar = bar
        dialKnob.position = dialPoint(shown)
        dialKnob.transform = Self.dialScale(dialDragging ? 1.1 : handleHover ? 1.08 : 1)
        dialLayer.addSublayer(dialKnob)
        // Chevrons hugging the thumb, along the ring's tangent there, drawn as pre-rendered pixel sprites of the nearest of eight directions (no rotated layers).
        dialChevrons = []
        let fv = Self.dialVectors[shown]
        if dialAvail.count > 1 {
            let kp = dialKnob.position
            var tx = g.rx * fv.1, ty = -g.ry * fv.0
            let len = max(hypot(tx, ty), 0.001); tx /= len; ty /= len
            let edge = min(abs(tx) > 0.001 ? 11 / abs(tx) : .infinity, abs(ty) > 0.001 ? 7 / abs(ty) : .infinity)   // centre to the box edge along the tangent
            for side in [-1, 1] as [CGFloat] {
                let dx = side * tx, dy = side * ty
                let dir = (Int((atan2(dy, dx) / (.pi / 4)).rounded()) + 8) % 8
                let c = CALayer(); c.bounds = CGRect(x: 0, y: 0, width: 9, height: 9)
                let reach = edge + 3 + 4
                c.position = CGPoint(x: kp.x + dx * reach, y: kp.y + dy * reach)
                c.contents = Self.chevronImage(dir); c.contentsScale = 2; c.magnificationFilter = .nearest; c.minificationFilter = .nearest
                dialLayer.addSublayer(c); dialChevrons.append((c, .zero))
            }
            applyChevronState()
        }
        let kp = dialKnob.position
        dialAX.setAccessibilityParent(self); dialAX.setAccessibilityFrameInParentSpace(NSRect(x: kp.x - 11, y: kp.y - 7 + topH, width: 22, height: 14))
        dialAX.valueText = { [weak self] in "Facing " + (self?.facingName.lowercased() ?? "") }
        dialAX.step = { [weak self] d in self?.stepDial(d) }
        window?.invalidateCursorRects(for: self)
        dialLayer.isHidden = tab != 0
        if canvas.superlayer === arena { arena.insertSublayer(dialLayer, below: canvas) } else { arena.addSublayer(dialLayer) }   // the whole ring sits behind the buddy
    }

    /// The direction the pointer is nearest to on the ring, among the ones this animation has art for.
    private func dialRow(at p: CGPoint) -> Int? {
        let g = dialGeometry
        let nx = (p.x - g.c.x) / g.rx, ny = (p.y - g.c.y) / g.ry
        guard hypot(nx, ny) > 0.35 else { return nil }
        let a = atan2(ny, nx)
        func gap(_ r: Int) -> CGFloat { let v = Self.dialVectors[r]; var d = abs(atan2(v.1, v.0) - a); if d > .pi { d = 2 * .pi - d }; return d }
        return dialAvail.min { gap($0) < gap($1) }
    }

    private func dialHit(_ p: CGPoint) -> Bool {
        guard tab == 0 else { return false }   // the turntable belongs to the Buddy tab
        let g = dialGeometry, r = hypot((p.x - g.c.x) / g.rx, (p.y - g.c.y) / g.ry)
        return r > 0.55 && r < 1.45
    }

    private func dialMove(to p: CGPoint) {
        guard let r = dialRow(at: p) else { return }
        setDialRow(r)
    }
    private func setDialRow(_ r: Int) {
        guard r != facing else { return }
        facing = r; facingChanged = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)   // a click under the finger at every stop
        let from = dialKnob.position
        show(key, message: nil)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = CABasicAnimation(keyPath: "position"); slide.fromValue = NSValue(point: from); slide.toValue = NSValue(point: dialKnob.position)
            slide.duration = 0.1; slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dialKnob.add(slide, forKey: "slide")
        }
        if dialDragging { showDialChip() }
        NSAccessibility.post(element: dialAX, notification: .valueChanged)
    }
    /// Left / Right with the handle focused: the previous / next direction this animation has art for.
    private func stepDial(_ d: Int) {
        let order = dialAvail.sorted(); guard order.count > 1 else { return }
        let cur = dialAvail.contains(facing) ? facing : 2
        guard let i = order.firstIndex(of: cur) else { return }
        pushLookUndo("dial"); setDialRow(order[(i + d + order.count) % order.count])
    }
    /// Only the handle turns the buddy: its place, widened by 8 pt.
    private func handleHit(_ p: CGPoint) -> Bool {
        guard tab == 0, !editing, !priEditing, !dialLayer.isHidden else { return false }
        return CGRect(x: dialKnob.position.x - 19, y: dialKnob.position.y - 15, width: 38, height: 30).contains(p)   // the 22 x 14 thumb, 8 pt wider each way
    }
    /// A click on the ring or a tick does not turn anything: the handle gives a small nudge along the ring and the status line says how it works.
    private func nudgeHandle() {
        note("Drag the handle to turn the buddy")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fv = Self.dialVectors[dialAvail.contains(facing) ? facing : 2], g = dialGeometry
        var tx = g.rx * fv.1, ty = -g.ry * fv.0; let len = max(hypot(tx, ty), 0.001); tx = tx / len * 2; ty = ty / len * 2
        let a = CAKeyframeAnimation(keyPath: "position"); a.isAdditive = true
        a.values = [NSValue(point: .zero), NSValue(point: CGPoint(x: tx, y: ty)), NSValue(point: CGPoint(x: -tx, y: -ty)), NSValue(point: .zero)]
        a.keyTimes = [0, 0.3, 0.7, 1]; a.duration = 0.25
        dialKnob.add(a, forKey: "nudge")
    }
    private var facingName: String { facingLabel.stringValue.replacingOccurrences(of: " · SIDE ONLY", with: "") }
    /// The chevrons breathe (opacity and a 2 pt push outward, one `CABasicAnimation` each, no per-frame code) only until the handle has been dragged once
    /// and while the pointer is over the ring; otherwise they rest at 45%. Reduce Motion: still, 70%.
    private func applyChevronState() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (l, _) in dialChevrons {
            l.removeAnimation(forKey: "pulse")
            if reduce { l.opacity = 0.8 }
            else if !dialLearned || ringHover || handleHover || dialDragging {
                l.opacity = 1
                let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 0.45; o.toValue = 1
                o.duration = 1.2; o.autoreverses = true; o.repeatCount = .infinity; o.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.add(o, forKey: "pulse")
            } else { l.opacity = 0.55 }
        }
    }
    private func applyDialHover() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dialTrack?.strokeColor = NSColor(srgbRed: 0.28, green: 0.38, blue: 0.22, alpha: ringHover || handleHover || dialDragging ? 0.9 : 0.55).cgColor
        dialKnob.transform = Self.dialScale(dialDragging ? 1.1 : handleHover ? 1.08 : 1)
        dialBar?.backgroundColor = Self.dialBarColor(bright: handleHover || dialDragging)
        CATransaction.commit()
        applyChevronState()
    }
    /// The direction's name beside the handle while it is dragged (inside the canvas width, never over the metrics margin).
    private func showDialChip() {
        if dialChip.superlayer !== arena {
            dialChip.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.95).cgColor; dialChip.cornerRadius = 4
            dialChipText.fontSize = 8; dialChipText.font = NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy); dialChipText.contentsScale = 2
            dialChipText.foregroundColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor; dialChipText.alignmentMode = .center
            dialChip.addSublayer(dialChipText); arena.addSublayer(dialChip)
        }
        let name = facingName, w = CGFloat(name.count) * 5.4 + 14
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dialChip.bounds = CGRect(x: 0, y: 0, width: w, height: 14)
        dialChipText.string = name; dialChipText.frame = CGRect(x: 0, y: 2, width: w, height: 11)
        let p = dialKnob.position
        dialChip.position = CGPoint(x: min(max(p.x, w / 2 + 4), canvas.frame.maxX - w / 2), y: p.y - 28)
        dialChip.isHidden = false
        CATransaction.commit()
    }
    private func hideDialChip() { dialChip.isHidden = true; dialTicks.values.forEach { $0.opacity = 0.6 } }
    /// Right-click help for the ring and its handle.
    func ringHelp(at windowPoint: NSPoint) -> String? {
        let p = convert(windowPoint, from: nil), ap = CGPoint(x: p.x, y: p.y - topH)
        guard tab == 0, !editing, !priEditing, !dialLayer.isHidden, handleHit(ap) || dialHit(ap) else { return nil }
        return Tips.dialRing
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        guard tab == 0, !editing, !priEditing, !dialDragging else { return }
        let p = arenaPoint(event), h = handleHit(p), r = h || dialHit(p)
        if h != handleHover || r != ringHover { handleHover = h; ringHover = r; applyDialHover() }
    }
    override func mouseExited(with event: NSEvent) {
        if handleHover || ringHover { handleHover = false; ringHover = false; applyDialHover() }
    }
    override func accessibilityChildren() -> [Any]? {
        var c = super.accessibilityChildren() ?? []
        if tab == 0, !editing, !priEditing { c.append(dialAX) }
        return c
    }

    /// Shows or hides the menu bar canvas: with it the picture is clipped to the bar exactly as on screen; without it the buddy stands free
    /// (same scale). The guide fades in and out.
    private func applyBar(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.25 : 0)
        if !animated { CATransaction.setDisableActions(true) }
        canvas.masksToBounds = showBar
        canvas.backgroundColor = NSColor(white: 0.08, alpha: showBar ? 0.38 : 0).cgColor
        frameLine.opacity = showBar ? 1 : 0
        barTag.opacity = showBar ? 1 : 0
        barEdge?.opacity = showBar ? 1 : 0
        rebuildGuides(); guideLayer.opacity = showBar ? 1 : 0   // the gap / overlap brackets follow the window guide, with the same fade
        CATransaction.commit()
    }

    /// Sizes and places the buddy and the bubble inside the canvas at the shared scale: the buddy `sizePt` tall, standing `offsetPt` above the
    /// canvas floor, the bubble 16 x `bubbleScale` points with its tail over the middle and its bottom `min(size, room) - 17 + dy` above the feet
    /// (the same formula the real bubbles use).
    // MARK: Ghost overlays (align animations against each other)

    private var ghostKeys: Set<String> = []                      // variations shown translucent in every stage; gone when the window closes
    private var ghostPics: [String: (image: CGImage, flip: Bool, w: CGFloat, h: CGFloat, ratio: CGFloat)] = [:]
    private var ghostLayers: [String: CALayer] = [:]

    private func toggleGhost(_ k: String) {
        if ghostKeys.contains(k) { ghostKeys.remove(k); ghostPics[k] = nil; ghostLayers.removeValue(forKey: k)?.removeFromSuperlayer() }
        else { ghostKeys.insert(k) }
        strip.setGhosts(ghostKeys)
        refreshGhosts()
        fit()
    }

    /// Decodes the first picture of every ghosted variation at the direction chosen for it (cheap: a few small GIFs).
    private func refreshGhosts() {
        ghostPics = [:]
        let ref = art("walk")?.sprite
        for k in ghostKeys.union(onion && key != "walk" ? ["walk"] : []) {
            guard has(k) else { continue }
            let look = looks[k] ?? baseLook(for: k)
            let a = art(k, face: look.face) ?? art("walk").map { ($0.sprite, $0.angled, $0.mirrored) }
            guard let a, let img = a.sprite.frames.first else { continue }
            ghostPics[k] = (img, a.mirrored, CGFloat(img.width), CGFloat(img.height), CGFloat(max(ref?.frames[0].height ?? img.height, 1)) / CGFloat(max(img.height, 1)))   // 1:1 with the bar: size is the whole picture's height, no content normalising
        }
        for (k, l) in ghostLayers where ghostPics[k] == nil || k == key { l.removeFromSuperlayer(); ghostLayers[k] = nil }
    }

    /// Positions the translucent copies like the bar would stand them (each with its own size, height and sideways place).
    private func placeGhosts() {
        let k = Self.bubbleK, walkH = max(fitInfo.walkH, 1)
        for (g, pic) in ghostPics where g != key {
            let look = looks[g] ?? baseLook(for: g)
            let layer: CALayer
            if let l = ghostLayers[g] { layer = l } else {
                layer = CALayer(); layer.magnificationFilter = .nearest; layer.minificationFilter = .nearest; layer.opacity = 0.2
                layer.contents = pic.image
                ghostLayers[g] = layer
            }
            if layer.superlayer == nil {
                if spriteLayer.superlayer === canvas { canvas.insertSublayer(layer, below: spriteLayer) } else { canvas.addSublayer(layer) }
            }
            let scale = pic.ratio * CGFloat(look.size) * k / walkH
            layer.bounds = CGRect(x: 0, y: 0, width: pic.w * scale, height: pic.h * scale)
            let feet = barPt * k - CGFloat(look.offset) * k
            layer.position = CGPoint(x: canvas.bounds.width / 2 + CGFloat(look.dx) * layer.bounds.width, y: feet - layer.bounds.height / 2)
            layer.transform = pic.flip ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
            layer.isHidden = editing || priEditing
        }
    }

    /// The size bar column (value, fit dot, state pill) and the numbers behind the right-margin brackets, from the picture the stage really shows:
    /// the gap is the head's distance under the bar's top, the sink how far the lowest opaque pixel hangs under the yellow line, as a share of the drawn height.
    private func refreshOverlap() {
        sizeBar.fitDot = nil; sizeBar.accessText = nil; guideInfo = nil
        guard tab == 0, !editing, !priEditing, let path, let a = app.shownArt(of: path, key, face: facing), let m = LookSolver.measure(file: a.file, mirror: a.mirror), spriteLayer.bounds.height > 1 else { sizeBar.tip = Tips.size; return }
        let k = Double(Self.bubbleK), hPts = Double(spriteLayer.bounds.height) / k
        let boxBottom = Double(barPt) - Double(offsetPt)
        let headY = boxBottom - m.firstTop * hPts, lowY = boxBottom - m.firstBottom * hPts
        let yellow = Double(barPt) - LookSolver.yellowLine
        let dh = max(m.firstTop - m.firstBottom, 0.01) * hPts
        let overlap = max(lowY - yellow, 0) / dh
        let gapWarn = headY < app.topMargin - 0.5, sinkWarn = overlap > app.maxOverlap + 0.005
        guideInfo = GuideInfo(headY: headY, lowY: lowY, gap: headY, overlap: overlap, height: Double(offsetPt), gapWarn: gapWarn, sinkWarn: sinkWarn)
        sizeBar.unit = "pt"; sizeBar.fitDot = !(gapWarn || sinkWarn)
        let pct = Int((overlap * 100).rounded())
        sizeBar.accessText = "\(Int(sizePt.rounded())) points, \(isCustom(key) ? "custom" : "auto"), \(pct) percent below the bar, gap \(String(format: "%.1f", headY)) points"
        sizeBar.tip = headY < 0 ? Tips.sizeHeadOver : Tips.sizeReadout(pct, headY, Double(offsetPt))
    }

    // MARK: Metrics in the right margin (brackets: gap above the head, sink below the bar)

    private var gutterRect: CGRect { let x0 = canvas.frame.maxX; return CGRect(x: x0, y: canvas.frame.minY, width: max(sizeBar.frame.minX - 8 - x0, 0), height: canvas.frame.height) }
    private var guidesOK: Bool { showBar && tab == 0 && !editing && !priEditing && gutterRect.width >= 40 && guideInfo != nil }
    /// Draws the extension lines and brackets. They live only right of the canvas (the buddy is clipped by it), so a wide sprite never covers them.
    private func rebuildGuides() {
        guideLayer.sublayers = nil
        if guideLayer.superlayer !== arena { arena.addSublayer(guideLayer) }
        guideLayer.frame = arena.bounds
        guard guidesOK, let g = guideInfo else { guideLayer.isHidden = true; return }
        guideLayer.isHidden = false; guideLayer.opacity = 1
        let k = Self.bubbleK, gut = gutterRect, top = canvas.frame.minY
        let startX = min(canvas.frame.minX + spriteLayer.frame.maxX + 4, canvas.frame.maxX)
        let bx = gut.minX + 8 + 1.5
        func yy(_ barPts: Double) -> CGFloat { top + CGFloat(barPts) * k }
        let gapY = (yy(0) + yy(g.headY)) / 2, sinkY = (yy(Double(barPt) - LookSolver.yellowLine) + yy(g.lowY)) / 2
        var gapShift: CGFloat = 0, sinkShift: CGFloat = 0
        if g.overlap > 0.0001, abs(gapY - sinkY) < 10 { if gapY <= sinkY { sinkShift = 10 - abs(gapY - sinkY) } else { gapShift = 10 - abs(gapY - sinkY) } }
        func bracket(_ y1: CGFloat, _ y2: CGFloat, _ text: String, warn: Bool, shift: CGFloat) {
            let c = (warn ? NSColor.systemOrange : NSColor.white.withAlphaComponent(0.92)).cgColor
            let ext = CAShapeLayer(), ep = CGMutablePath()
            for y in [y1, y2] where startX < bx - 4 { ep.move(to: CGPoint(x: startX, y: y)); ep.addLine(to: CGPoint(x: bx, y: y)) }
            ext.path = ep; ext.strokeColor = c.copy(alpha: 0.55); ext.fillColor = nil; ext.lineWidth = 1; ext.lineDashPattern = [3, 3]
            guideLayer.addSublayer(ext)
            let br = CAShapeLayer(), bp = CGMutablePath()
            bp.move(to: CGPoint(x: bx - 3, y: y1)); bp.addLine(to: CGPoint(x: bx + 3, y: y1)); bp.move(to: CGPoint(x: bx, y: y1)); bp.addLine(to: CGPoint(x: bx, y: y2))
            bp.move(to: CGPoint(x: bx - 3, y: y2)); bp.addLine(to: CGPoint(x: bx + 3, y: y2))
            br.path = bp; br.strokeColor = c; br.fillColor = nil; br.lineWidth = 1.5
            guideLayer.addSublayer(br)
            let t = CATextLayer(); t.string = text; t.fontSize = 9; t.font = NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy); t.foregroundColor = c; t.contentsScale = 2
            t.shadowColor = NSColor.black.cgColor; t.shadowOpacity = 0.5; t.shadowRadius = 1; t.shadowOffset = .zero
            t.frame = CGRect(x: bx + 7, y: (y1 + y2) / 2 - 6 + shift, width: max(sizeBar.frame.minX - 4 - (bx + 7), 10), height: 12)
            guideLayer.addSublayer(t)
        }
        if abs(g.gap) * Double(k) >= 1 { bracket(yy(0), yy(g.headY), String(format: "%.1f", g.gap), warn: g.gapWarn || g.gap < 0, shift: gapShift) }
        if g.overlap > 0.0001 { bracket(yy(Double(barPt) - LookSolver.yellowLine), yy(g.lowY), "\(Int((g.overlap * 100).rounded()))%", warn: g.sinkWarn, shift: sinkShift) }
    }
    /// Gutter too narrow for brackets: the numbers go to the status line instead (only with the window guide on).
    private func pokeGuides() {
        if showBar, tab == 0, !editing, !priEditing, guideInfo != nil, gutterRect.width < 40 { note(readoutText().0) }
    }

    private func fit() {
        CATransaction.begin(); CATransaction.setDisableActions(true)   // placing the buddy never slides it from the corner
        defer { CATransaction.commit() }
        let k = Self.bubbleK
        let pic = fitInfo
        let scale = pic.ratio * sizePt * k / max(pic.walkH, 1)
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: pic.frameW * scale, height: pic.frameH * scale)
        let feet = barPt * k - offsetPt * k   // the bar's bottom, not the box's: the box reaches lower
        spriteLayer.position = CGPoint(x: canvas.bounds.width / 2 + CGFloat(shiftFrac) * spriteLayer.bounds.width, y: feet - spriteLayer.bounds.height / 2)
        let side = 16 * k * bubbleScale
        let room = barPt - offsetPt
        let bottom = (min(sizePt, room) - 17 + bubbleDY) * k
        bubbleLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        for l in bubbleLayer.sublayers ?? [] { l.bounds = bubbleLayer.bounds; l.position = CGPoint(x: side / 2, y: side / 2) }
        let sgn: CGFloat = bubbleFlip ? -1 : 1   // mirrored: the tail is on the other side and so is the nudge
        bubbleLayer.position = CGPoint(x: canvas.bounds.width / 2 + sgn * (bubbleDX * k + 0.1 * side), y: feet - bottom - side / 2)
        placeGhosts()
        refreshOverlap(); rebuildGuides()
        let sig = [sizePt, offsetPt]
        if let l = lastGuideSig, l != sig { pokeGuides() }
        lastGuideSig = sig
    }

    private func placeBubble() { fit() }

    /// Shows the chosen symbol in the preview bubble and mirrors its frame when Flip is on (the glyph keeps facing forward).
    private func applyBubbleLook() {
        guard let art = Bubble.named(symbol) ?? Bubble.exclaimArt else { return }
        bubbleLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        for (i, img) in [art.frame, art.glyph].enumerated() {
            let l = CALayer(); l.bounds = bubbleLayer.bounds; l.position = CGPoint(x: bubbleLayer.bounds.midX, y: bubbleLayer.bounds.midY); l.contents = img
            l.magnificationFilter = .nearest; l.minificationFilter = .nearest
            if i == 0, bubbleFlip { l.transform = CATransform3DMakeScale(-1, 1, 1) }
            bubbleLayer.addSublayer(l)
        }
        flipChip.isOn = bubbleFlip
    }

    static let symbolNames = ["exclaim", "question", "dots", "heart", "note", "spark", "check", "cross", "bolt", "frown", "hourglass", "rocket", "merge", "conflict", "bell", "trophy", "headphones", "drive", "hot", "memory"]
    private func buildSymbols() {
        let items = Self.symbolNames.compactMap { n -> (title: String, key: String, image: CGImage?)? in
            guard let a = Bubble.named(n) else { return nil }
            let side = 16
            guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            for img in [a.frame, a.glyph] { ctx.draw(img, in: CGRect(x: 0, y: 0, width: side, height: side)) }
            return (n, n, ctx.makeImage())
        }
        symStrip.set(items, current: symbol)
    }
    private func stepSymbol(_ d: Int) {
        let all = Self.symbolNames.filter { Bubble.named($0) != nil }
        guard let i = all.firstIndex(of: symbol) else { return }
        pickSymbol(all[(i + d + all.count) % all.count])
    }
    private func pickSymbol(_ n: String) {
        symbol = n; symStrip.select(n)
        CATransaction.begin(); CATransaction.setDisableActions(true); applyBubbleLook(); fit(); CATransaction.commit()
    }

    // Direct manipulation. Buddy tab: drag the buddy to move it (height and sideways place), drag a corner square to scale it from the feet (Alt: from the centre).
    // Bubble tab: drag the bubble, drag its corners to scale it. While dragging, the animation freezes on its first picture (the Walk ghost stays behind) and
    // resumes on release.
    private func arenaPoint(_ e: NSEvent) -> CGPoint { let p = convert(e.locationInWindow, from: nil); return CGPoint(x: p.x, y: p.y - topH) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var buddyBox: CGRect { spriteLayer.convert(spriteLayer.bounds, to: arena) }
    private var bubbleBox: CGRect { bubbleLayer.convert(bubbleLayer.bounds, to: arena) }
    private func readoutText() -> (String, Bool) {
        guard let g = guideInfo else { return ("\(Int(sizePt.rounded())) pt", false) }
        return ("\(Int(sizePt.rounded())) pt, gap \(String(format: "%.1f", g.gap)), \(Int((g.overlap * 100).rounded()))% below, height \(String(format: "%+.1f", g.height))", g.gapWarn || g.sinkWarn || g.gap < 0)
    }
    private func showReadout() {
        let (t, warn) = readoutText()
        let box = buddyBox
        CATransaction.begin(); CATransaction.setDisableActions(true)
        readout.string = NSAttributedString(string: t, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .heavy), .foregroundColor: warn ? NSColor.systemOrange : NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)])
        let w = CGFloat(t.count) * 6.4 + 12
        readout.bounds = CGRect(x: 0, y: 0, width: w, height: 16)
        readout.position = CGPoint(x: min(max(box.midX, w / 2 + 4), arena.bounds.width - w / 2 - 4), y: max(box.minY - 12, 12))
        readout.isHidden = false
        CATransaction.commit()
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = arenaPoint(event)
        if editing {   // the picture shown is dragged to where it should stand
            stopPlay()
            guard edAdj.indices.contains(edSel) else { return }
            dragPushed = false
            if edHandles.contains(where: { !$0.isHidden && $0.frame.insetBy(dx: -6, dy: -6).contains(p) }) {   // a corner: scale about the feet
                let anchor = CGPoint(x: spriteLayer.position.x, y: spriteLayer.position.y + spriteLayer.bounds.height / 2)
                scaleDrag = (anchor, max(hypot(p.x - anchor.x, p.y - anchor.y), 8), edAdj[edSel][0]); return
            }
            if spriteLayer.frame.insetBy(dx: -6, dy: -6).contains(p) {
                if event.clickCount == 2 { resetPicture(); return }   // double click: back to plain
                frameDrag = (p, edAdj[edSel][1], edAdj[edSel][2]); NSCursor.closedHand.set()
            }
            return
        }
        guard !priEditing, tab < 2 else { return }
        if tab == 1 {   // the bubble: its corners scale it, the rest moves it; a click on the buddy goes back to the Buddy tab
            let b = bubbleBox
            if b.insetBy(dx: -8, dy: -8).contains(p) { pushLookUndo("bubble"); dragging = true; dragStart = (p, bubbleDX, bubbleDY); NSCursor.closedHand.set(); return }
            if buddyBox.insetBy(dx: -6, dy: -6).contains(p) { setTab(0) }
            return
        }
        dialFocused = handleHit(p)
        if dialFocused { pushLookUndo("dial"); dialDragging = true; NSCursor.closedHand.set(); applyDialHover(); dialTicks.values.forEach { $0.opacity = 1 }; showDialChip(); dialMove(to: p); return }
        if dialHit(p) { nudgeHandle(); return }   // a tick or the bare ring: nothing turns
        let box = buddyBox
        if bubbleLayer.opacity > 0, bubbleBox.insetBy(dx: -6, dy: -6).contains(p), !box.contains(p) { setTab(1); return }   // the faint bubble on the stage opens the Bubble tab
        if box.insetBy(dx: -6, dy: -6).contains(p) {
            if event.clickCount == 2 { resetToAuto(selectedKeys); return }
            pushLookUndo("drag"); beginFreeze()
            moveDrag = (p, offsetPt, shiftFrac); NSCursor.closedHand.set(); showReadout()
        }
    }
    override func mouseDragged(with event: NSEvent) {
        if editing, let sd = scaleDrag, edAdj.indices.contains(edSel) {
            let p = arenaPoint(event)
            let s = min(max((sd.s0 * Double(hypot(p.x - sd.anchor.x, p.y - sd.anchor.y) / sd.d0) * 100).rounded() / 100, 0.2), 3)
            if s != edAdj[edSel][0] {
                if !dragPushed { pushUndo(); dragPushed = true }   // one undo step per drag
                edAdj[edSel][0] = s; showSelected(); refreshSave()
            }
            return
        }
        if editing, let d = frameDrag, edAdj.indices.contains(edSel), let sp = edFrames {
            let f = sp.frames[edSeq[edSel]], h: CGFloat = min(170, floorY - 50), w = CGFloat(f.width) * h / CGFloat(f.height)
            let p = arenaPoint(event)
            let nx = min(max(d.dx + Double((p.x - d.p.x) / w), -1), 1), ny = min(max(d.dy - Double((p.y - d.p.y) / h), -1), 1)
            if nx != edAdj[edSel][1] || ny != edAdj[edSel][2] {
                if !dragPushed { pushUndo(); dragPushed = true }   // one undo step per drag
                edAdj[edSel][1] = nx; edAdj[edSel][2] = ny; showSelected(); refreshSave()
            }
            return
        }
        if moveMode, let d = moveDrag {
            let p = arenaPoint(event), k = Self.bubbleK
            let r = key == "walk" ? offsetRange : variantOffsetRange, lo = CGFloat(r.lowerBound), hi = CGFloat(r.upperBound)
            offsetPt = min(max(((d.off - (p.y - d.p.y) / k) * 10).rounded() / 10, lo), hi)
            shiftFrac = event.modifierFlags.contains(.shift) ? d.shift : min(max(d.shift + Double((p.x - d.p.x) / max(spriteLayer.bounds.width, 1)), -0.6), 0.6)   // Shift locks to the vertical axis
            offsetChanged = true; shiftChanged = true
            offsetBar.value = Double(offsetPt)
            CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
            showReadout(); refreshSave(); return
        }
        if dialDragging { dialMove(to: arenaPoint(event)); return }
        guard dragging, let st = dragStart else { return }
        let p = arenaPoint(event), k = Self.bubbleK
        bubbleDX = min(max((st.dx + (p.x - st.p.x) / k).rounded(), CGFloat(bubbleXRange.lowerBound)), CGFloat(bubbleXRange.upperBound))
        bubbleDY = min(max((st.dy - (p.y - st.p.y) / k).rounded(), -60), 60)
        bubbleChanged = true
        groupSync()
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        refreshSave()
        let atEdge = bubbleDX <= CGFloat(bubbleXRange.lowerBound) || bubbleDX >= CGFloat(bubbleXRange.upperBound) || abs(bubbleDY) >= 60
        note(atEdge ? "Bubble is at the edge of the window" : "x \(Int(bubbleDX)), y \(Int(bubbleDY)), " + String(format: "%.1fx", Double(bubbleScale)))
    }
    /// Pinch (trackpad) or scroll over the buddy to resize it from the feet; over the bubble in the Bubble tab it resizes the bubble.
    override func magnify(with event: NSEvent) { scaleBy(1 + event.magnification) }
    override func scrollWheel(with event: NSEvent) {
        guard !editing, !priEditing, tab < 2 else { super.scrollWheel(with: event); return }
        let p = arenaPoint(event)
        guard (tab == 1 ? bubbleBox : buddyBox).insetBy(dx: -10, dy: -10).contains(p) else { super.scrollWheel(with: event); return }
        scaleBy(1 + event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.004 : 0.03))
    }
    private func scaleBy(_ factor: CGFloat) {
        guard factor.isFinite, factor > 0, !editing, !priEditing else { return }
        if tab == 1 {
            applyScale(min(max(bubbleScale * factor, CGFloat(bubbleScaleRange.lowerBound)), CGFloat(bubbleScaleRange.upperBound)))
            return
        }
        guard tab == 0 else { return }
        pushLookUndo("pinch")
        sizePt = min(max((sizePt * factor * 10).rounded() / 10, CGFloat(sizeRange.lowerBound)), CGFloat(sizeRange.upperBound))   // the feet stay where they are
        sizeChanged = true; sizeBar.value = Double(sizePt)
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        showReadout(); refreshSave()
        readoutHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.readout.isHidden = true }
        readoutHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
    }
    override func mouseUp(with event: NSEvent) {
        let wasPlacing = moveDrag != nil, wasDial = dialDragging
        moveDrag = nil; frameDrag = nil; scaleDrag = nil; dragging = false; dialDragging = false; NSCursor.arrow.set()
        if wasDial {   // the first completed drag: the pulse stops and the FORWARD / BACK captions go
            hideDialChip()
            if !dialLearned { UserDefaults.standard.set(1, forKey: "dialLearned"); dialCaptions.forEach { $0.removeFromSuperlayer() }; dialCaptions = [] }
            applyDialHover()
            window?.invalidateCursorRects(for: self)
        }
        if wasPlacing { endFreeze(); readout.isHidden = true }
        refreshSave()
        if event.clickCount == 1, wasPlacing, tab == 0, groupKeys.count > 1 { say("Editing \(groupKeys.count) animations: the change went to all of them.") }
    }
    /// While dragging, the animation stands still on its first picture (what the old MOVE button did) with the Walk ghost behind it.
    private func beginFreeze() {
        guard !moveMode else { return }
        enterMove(silent: true)
    }
    private func endFreeze() { exitMove() }

    // Keyboard: arrows nudge 1 pt (Shift 5), + / - scale 1 pt, Space plays or pauses, [ ] step the animations, Esc leaves things.
    override func keyDown(with event: NSEvent) {
        if editing {   // the frame editor: arrows pick the picture, Delete removes it, Space plays
            switch event.keyCode {
            case 49: playing ? stopPlay() : startPlay()
            case 123: stepFrame(-1)
            case 124: stepFrame(1)
            case 51, 117: deleteFrame()
            default: super.keyDown(with: event)
            }
            return
        }
        guard !priEditing else { super.keyDown(with: event); return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 5 : 1
        switch event.keyCode {
        case 123 where dialFocused && tab == 0: stepDial(-1)
        case 124 where dialFocused && tab == 0: stepDial(1)
        case 123: nudge(dx: -step, dy: 0)
        case 124: nudge(dx: step, dy: 0)
        case 125: nudge(dx: 0, dy: -step)
        case 126: nudge(dx: 0, dy: step)
        case 49: togglePause()
        case 44 where event.modifierFlags.contains(.shift): replayTour()   // ?
        default:
            switch event.charactersIgnoringModifiers ?? "" {
            case "[": stepAnimation(-1)
            case "]": stepAnimation(1)
            case "+", "=": nudgeSize(step)
            case "-", "_": nudgeSize(-step)
            default: super.keyDown(with: event)
            }
        }
    }
    override func cancelOperation(_ sender: Any?) {
        if tourStep >= 0 { endTour(); return }
        if app.resyncRunning { resyncCommand(); return }
        if !unsavedBar.isHidden { dismissUnsavedBar(); return }
        if editing { leaveEditor(); return }   // Esc is the same as the Back arrow (it asks first when there are unsaved picture edits)
        if moveMode { exitMove(); readout.isHidden = true; return }
        if groupKeys.count > 1 { clearSelection() }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command), !(window?.firstResponder is NSText) else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch (event.charactersIgnoringModifiers ?? "").lowercased() {
        case "s": save(); return true
        case "z": if editing { shift ? redoEdit() : undoEdit() } else { shift ? redoLooks() : undoLooks() }; return true
        case "a": if !editing, !priEditing, tab == 0 { selectAll(); return true }; return false
        case "d": if editing { duplicateFrame(); return true }; return false
        default: return false
        }
    }
    private func nudge(dx: CGFloat, dy: CGFloat) {
        guard tab == 0, !editing else { return }
        pushLookUndo("nudge")
        let r = key == "walk" ? offsetRange : variantOffsetRange
        offsetPt = min(max(offsetPt + dy, CGFloat(r.lowerBound)), CGFloat(r.upperBound))
        shiftFrac = min(max(shiftFrac + Double(dx / max(spriteLayer.bounds.width / Self.bubbleK, 1)), -0.6), 0.6)
        offsetChanged = offsetChanged || dy != 0; shiftChanged = shiftChanged || dx != 0
        offsetBar.value = Double(offsetPt)
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        refreshSave()
    }
    private func nudgeSize(_ d: CGFloat) {
        guard tab == 0, !editing else { return }
        pushLookUndo("nudgesize")
        sizePt = min(max(sizePt + d, CGFloat(sizeRange.lowerBound)), CGFloat(sizeRange.upperBound)); sizeChanged = true; sizeBar.value = Double(sizePt)
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        refreshSave()
    }
    private func togglePause() {
        paused.toggle()
        spriteLayer.speed = paused ? 0 : Float(speeds[key] ?? 1)
        say(paused ? "Paused. Space plays again." : "Playing.")
    }

    override func resetCursorRects() {
        if tab == 1 { let r = bubbleLayer.convert(bubbleLayer.bounds, to: arena); addCursorRect(NSRect(x: r.minX, y: r.minY + topH, width: r.width, height: r.height), cursor: .openHand) }
        else if tab == 0, !editing, !priEditing, !dialLayer.isHidden { let p = dialKnob.position; addCursorRect(NSRect(x: p.x - 19, y: p.y - 15 + topH, width: 38, height: 30), cursor: .openHand) }   // the ring itself stays an arrow
    }

    /// Height in pixels of the opaque part of a picture, over up to eight of its frames.
    static func contentHeight(of sprite: Sprite) -> Int {
        var lo = Int.max, hi = -1
        let step = max(sprite.frames.count / 8, 1)
        for f in stride(from: 0, to: sprite.frames.count, by: step) {
            let img = sprite.frames[f]
            let w = img.width, h = img.height
            var px = [UInt8](repeating: 0, count: w * h)
            guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { continue }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            for y in 0..<h where px[(y * w)..<((y + 1) * w)].contains(where: { $0 > 8 }) { lo = min(lo, y); hi = max(hi, y) }
        }
        return hi >= lo ? hi - lo + 1 : 0
    }

    private func decode(_ file: String) -> Sprite? { loadSprite(path: file, scale: 2, height: 96) }

    /// The directions this animation has art for: the side view it always has, plus every angled file the pack carries for it (walk and idle
    /// have all eight, the other moods the 3/4 view). Plain sprites and extra animations only have their side view.
    /// The row that is the left-right mirror of a direction (down-right <-> down-left, ...): its art flipped gives this direction.
    static func mirrorRow(_ r: Int) -> Int { [0: 0, 1: 7, 2: 6, 3: 5, 4: 4, 5: 3, 6: 2, 7: 1][((r % 8) + 8) % 8] ?? r }
    /// Rows on the left half of the turntable walk west: the red arrow points that way.
    static func walksWest(_ r: Int) -> Bool { r == 5 || r == 6 || r == 7 }

    private func availableRows(for k: String) -> Set<Int> {
        var rows: Set<Int> = [2, 6]   // a side view always comes with its mirror (a left view without its own art is the right view flipped)
        guard !variants.isEmpty, let path, !k.hasPrefix("x:") else { return rows }
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
        for r in 0..<8 where FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(k)-\(r).gif").path) { rows.insert(r); rows.insert(Self.mirrorRow(r)) }   // every direction also has its mirror
        return rows
    }

    /// The picture for an animation at the chosen angle: the pack's angled file when it has one (walk and idle have every angle, the
    /// other moods the 3/4 view), else the animation's own side-on picture. Never another animation standing in for it.
    private func art(_ k: String, face: Int? = nil) -> (sprite: Sprite, angled: Bool, mirrored: Bool)? {
        guard let side = file(k) else { return nil }
        let facing = face ?? self.facing
        if facing != 2, !variants.isEmpty, let path, !k.hasPrefix("x:") {
            let name = "\(k)-\(facing).gif"
            let f = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles/\(name)").path
            if FileManager.default.fileExists(atPath: f), let a = decode(f) { return (app.applyFrameEdit(a, path: path, key: k), true, false) }
            let m = Self.mirrorRow(facing)   // no art for this direction: the opposite direction's art, flipped
            let mf = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles/\(k)-\(m).gif").path
            if m != facing, FileManager.default.fileExists(atPath: mf), let a = decode(mf) { return (app.applyFrameEdit(a, path: path, key: k), true, true) }
        }
        return decode(side).map { (app.applyFrameEdit($0, path: path, key: k), false, AppDelegate.plainMirror(k, facing)) }
    }

    /// Shows an animation (`message` is the dialogue line, nil = a plain description).
    /// A pick from the strip: the new animation comes in from the side it lies on.
    private func pick(_ k: String) {
        let order = animationItems().map(\.key)
        let d = (order.firstIndex(of: k) ?? 0) - (order.firstIndex(of: key) ?? 0)
        show(k, message: nil, from: d == 0 ? 0 : (d > 0 ? 1 : -1))
    }

    /// The arrows: the previous / next animation of this Pokémon (wrapping round), sliding in with a sheen.
    private func stepAnimation(_ d: Int) {
        let order = animationItems().map(\.key)
        guard !order.isEmpty else { return }
        let i = ((order.firstIndex(of: key) ?? 0) + d + order.count) % order.count
        show(order[i], message: nil, from: d)
    }

    func show(_ k: String, message: String?, flashIt: Bool = false, from dir: Int = 0) {
        guard has(k), path != nil else { return }
        if k != key { switchLook(to: k) }
        key = k
        selectAnim(k)
        let walkArt = art("walk")?.sprite
        var picture: Sprite
        var angled = false, flipArt = false
        var rotate = false
        if let a = art(k) { picture = a.sprite; angled = a.angled; flipArt = a.mirrored }
        else if let w = walkArt { picture = w; rotate = k == "sleep" }   // a plain sprite "sleeps" lying on its side
        else { return }
        facingLabel.stringValue = ["FRONT", "3/4 RIGHT", "SIDE RIGHT", "3/4 BACK RIGHT", "BACK", "3/4 BACK LEFT", "SIDE LEFT", "3/4 LEFT"][facing]
            + (angled || facing == 2 ? "" : " · SIDE ONLY")
        dialAvail = availableRows(for: k)
        CATransaction.begin(); CATransaction.setDisableActions(true); installDial(); CATransaction.commit()
        // Every animation is drawn with the creature the same size: scaled so its content is as tall as the walk picture's.
        let ref = walkArt ?? picture
        fitInfo = (CGFloat(picture.frames[0].width), CGFloat(picture.frames[0].height), CGFloat(max(ref.frames[0].height, 1)), CGFloat(max(ref.frames[0].height, 1)) / CGFloat(max(picture.frames[0].height, 1)))   // 1:1 with the bar: size is the whole picture's height, as the bar loads it
        refreshGhosts()
        fit()
        spriteLayer.contentsScale = 1
        spriteLayer.removeAllAnimations()
        paused = false
        spriteLayer.speed = Float(speeds[k] ?? 1)
        speedSteps.value = speeds[k] ?? 1
        spriteLayer.contents = picture.frames.first
        curPicture = picture
        if !moveMode, let a = frameAnimation(for: picture) { spriteLayer.add(a, forKey: "frames") }   // Move keeps every animation frozen on its first picture
        var t = CATransform3DIdentity
        if flipArt { t = CATransform3DScale(t, -1, 1, 1) }   // a direction without its own art: the opposite direction's art mirrored
        if rotate { t = CATransform3DRotate(t, .pi / 2, 0, 0, 1) }
        spriteLayer.transform = t
        let name = k.hasPrefix("x:") ? String(k.dropFirst(2)) : (Self.moodNames[k] ?? k)
        showing = "\(k) angled=\(angled) facing=\(facing) frames=\(picture.frames.count) w=\(Int(spriteLayer.bounds.width)) h=\(Int(spriteLayer.bounds.height)) speed=\(speeds[k] ?? 1) file=\((file(k) as NSString?)?.lastPathComponent ?? "")"
        nameLabel.stringValue = buddyName
        say(message ?? (tab == 1 ? bubbleScopeText : "\(buddyName.uppercased()) uses \(name)!"))
        refreshBubbleChrome()   // the Bubble tab's readouts follow the animation now shown (applyLook ran before `key` changed)
        layout()
        if flashIt { burst() }   // a new Pokémon flashes in; moving between its animations has no transition at all
    }

    private func rebuildExtras() { rebuildMenus() }

    /// A reaction test: plays the matching animation with its message (pain falls back to the hurt art when the Pokémon has no pain).
    private func react(_ k: String, _ text: String) {
        let use = has(k) ? k : "sad"
        show(use, message: String(format: text, buddyName.uppercased()))
    }

    /// The new animation arrives: it slides in from the side it lies on, snapping to its place, while a bright sheen sweeps across the canvas.
    private func transitionIn(from dir: Int) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let d = CGFloat(dir)
        let slide = CAKeyframeAnimation(keyPath: "position.x"); slide.isAdditive = true
        slide.values = [d * 70, d * -8, 0]; slide.keyTimes = [0, 0.7, 1]; slide.duration = 0.34
        slide.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.22
        let squash = CAKeyframeAnimation(keyPath: "transform.scale.y"); squash.isAdditive = false
        spriteLayer.add(slide, forKey: "slideIn"); spriteLayer.add(fade, forKey: "fadeIn")
        _ = squash
        let sheen = CAGradientLayer()
        sheen.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.55).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0.5); sheen.endPoint = CGPoint(x: 1, y: 0.5)
        let band = arena.bounds.width * 0.28
        sheen.frame = CGRect(x: 0, y: 0, width: band, height: arena.bounds.height)
        arena.addSublayer(sheen)
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = d > 0 ? arena.bounds.width + band : -band; sweep.toValue = d > 0 ? -band : arena.bounds.width + band
        sweep.duration = 0.42; sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { sheen.removeFromSuperlayer() }
        sheen.add(sweep, forKey: "sweep")
        sheen.position.x = d > 0 ? -band : arena.bounds.width + band
        CATransaction.commit()
    }

    /// The summoning: a white flash, the buddy grows out of the light and the dialogue announces it.
    private func appear() { show("walk", message: "A wild \(buddyName.uppercased()) appeared!", flashIt: true) }

    private func burst() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let f = CAKeyframeAnimation(keyPath: "opacity")
        f.values = [0, 1, 0.2, 0.8, 0]; f.keyTimes = [0, 0.2, 0.45, 0.6, 1]; f.duration = 0.6
        flash.add(f, forKey: "flash")
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.05, 1.25, 0.95, 1]; pop.keyTimes = [0, 0.5, 0.75, 1]; pop.duration = 0.55
        spriteLayer.add(pop, forKey: "pop")
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = arena.bounds.width * 0.5 + 60; slide.toValue = arena.bounds.width * 0.5; slide.duration = 0.45
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        spriteLayer.add(slide, forKey: "slide")
    }

    /// Types the dialogue line out letter by letter (a short-lived timer that exists only while the window is open and a line is typing).
    private func say(_ text: String) {
        typer?.invalidate(); noteTimer?.cancel(); lastSaid = text; toastAction = nil; refreshStatusAction()
        dialogue.text = ""
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { dialogue.text = text; return }
        var i = 0
        let chars = Array(text)
        typer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            i += 1
            self.dialogue.text = String(chars.prefix(i))
            if i >= chars.count { t.invalidate(); self.typer = nil }
        }
    }

    /// A message for the status line (results of actions): shown at once, with an Undo link when it changed data; after a few seconds the line goes back to the
    /// dialogue (one-shot, no polling).
    private func note(_ text: String, undo: (() -> Void)? = nil) {
        typer?.invalidate(); typer = nil; noteTimer?.cancel()
        dialogue.text = text
        toastAction = undo.map { u in ("Undo", { [weak self] in self?.toastAction = nil; u(); self?.refreshStatusAction() }) }
        refreshStatusAction()
        let w = DispatchWorkItem { [weak self] in guard let self else { return }; self.toastAction = nil; self.dialogue.text = self.lastSaid; self.refreshStatusAction() }
        noteTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo == nil ? 8 : 12), execute: w)
    }

    /// The footer's Group button shows its state: lit while animations are grouped, with their number as a badge.
    private func refreshGroupChip() {
        groupChip.isOn = groupKeys.count > 1
        groupChip.badge = groupKeys.count > 1 ? groupKeys.count : 0
        groupChip.tip = groupKeys.count > 1 ? Tips.editing(groupKeys.count) : Tips.selectAll
    }

    /// The real buddy changed (a pick elsewhere): the preview keeps what it shows.
    private var skyShown: AppDelegate.SkyPhase?
    func reload() { loadBarSettings(); if skyShown != app.skyPhase() { paintArena() }; fit(); CATransaction.flush() }

    #if SELFTEST
    var stateForTest: String { "\(showing) drawnH=\(Int(spriteLayer.bounds.height)) k=\(Self.bubbleK) look=\(Int(sizePt)),\(Int(offsetPt)),\(Int(bubbleDX)),\(Int(bubbleDY)),\(bubbleScale),\(facing) moveMode=\(moveMode) frozen=\(spriteLayer.animation(forKey: "frames") == nil) ghosts=\(ghostLayers.count) ghostOpacity=\(ghostLayers.values.first?.opacity ?? -1)" }
    var dialogueForTest: String { dialogue.text }
    func testReaction(_ i: Int) { if Self.reactions.indices.contains(i) { react(Self.reactions[i].key, Self.reactions[i].text) } }
    func testFace(_ f: Int) { facing = f; facingChanged = true; show(key, message: nil) }
    func testShow(_ k: String) { show(k, message: nil) }
    func testGroup(_ keys: String) { groupKeys = Set(keys.split(separator: ",").map(String.init).filter { has($0) }); syncBase = draftLook; syncSpeed = speeds[key] ?? 1; strip.setGroup(groupKeys) }
    func testSize(_ v: Double) { sizeBar.onChange?(v) }
    func testSync() { syncSmart(wait: true) }
    func testEvent(_ id: String, _ key: String) { setTab(2); eventDraft[id] = key.isEmpty ? nil : key; rebuildEvents(); refreshSave() }
    var eventsInfo: String { "tab=\(tab) rows=\(eventsPanel.rows.count) shown=\(!eventsPanel.isHidden) draft=\(eventDraft.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")) saveDim=\(saveButton.dim)" }
    var savedDimForTest: Bool { saveButton.dim }
    func testLooks() -> String { looks.keys.sorted().map { "\($0)=\(Int(looks[$0]!.size)),\(Int(looks[$0]!.offset))" }.joined(separator: " ") + " dirty=" + dirtyLooks.sorted().joined(separator: ",") + " group=" + groupKeys.sorted().joined(separator: ",") }
    func testSpeed(_ v: Double) { speeds[key] = v; spriteLayer.speed = Float(v); speedSteps.value = v }
    func testSave() { performSave() }   // synchronous, without the progress animation
    func testWheel(_ which: String) {}
    func testCloseWheel() {}
    /// `settings act <command...>`: drives the studio's interactions with real events and the real code paths; prints the state afterwards.
    func testInteract(_ a: [String]) -> String {
        func event(_ type: NSEvent.EventType, _ arena: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
            guard let w = window else { return nil }
            let pt = convert(NSPoint(x: arena.x, y: arena.y + topH), to: nil)
            return NSEvent.mouseEvent(with: type, location: pt, modifierFlags: flags, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
        }
        func num(_ i: Int) -> CGFloat { a.count > i ? CGFloat(Double(a[i]) ?? 0) : 0 }
        switch a.first ?? "state" {
        case "drag":   // drag the buddy by (dx, dy) stage points
            let b = buddyBox, c = CGPoint(x: b.midX, y: b.midY)
            if let d = event(.leftMouseDown, c), let m = event(.leftMouseDragged, CGPoint(x: c.x + num(1), y: c.y + num(2))), let u = event(.leftMouseUp, CGPoint(x: c.x + num(1), y: c.y + num(2))) { mouseDown(with: d); mouseDragged(with: m); mouseUp(with: u) }
        case "pinch": scaleBy(num(1))   // a factor, like a pinch
        case "select": selectAnimation(a.count > 1 ? a[1] : key, a.count > 2 ? (a[2] == "cmd" ? .command : (a[2] == "shift" ? .shift : [])) : [])
        case "selectall": selectAll()
        case "nudge": nudge(dx: num(1), dy: num(2))
        case "auto":
            guard let path else { break }
            var cur: [String: [Double]] = [:]
            for (k, l) in looks { cur[k] = [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx] }
            let keys = a.count > 1 ? Set(a[1].split(separator: ",").map(String.init)) : selectedKeys
            pushLookUndo("auto")
            applyAuto(app.smartLooks(path, from: cur, refitWalk: keys.contains("walk")), keys, path)
        case "actions":   // actions list | actions run <id> [shift] | actions include on|off | actions open | actions close
            let sub = a.count > 1 ? a[1] : "list"
            if sub == "run", a.count > 2 { actionItems().compactMap { $0 }.first { $0.id == a[2] }?.run(a.count > 3 && a[3] == "shift") }
            if sub == "open" { showActions() }
            if sub == "close" { actionsPop?.close() }
            let its = actionItems()
            let v = actionsPop?.contentViewController?.view as? ActionsMenuView
            let alpha = v?.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.alphaComponent } ?? -1
            var inside = "n/a"
            if let v, let w = window, let pw = v.window { inside = "\(w.frame.insetBy(dx: -300, dy: -300).contains(pw.frame))" }
            return "ACTIONS tab=\(tab) items=[\(its.map { $0?.title ?? "-" }.joined(separator: "|"))] ids=[\(its.compactMap { $0?.id }.joined(separator: ","))] longest=\(its.compactMap { $0?.title.count }.max() ?? 0) maxTip=\(its.compactMap { $0?.tip.count }.max() ?? 0) popAlpha=\(alpha) popInside=\(inside) height=\(Int(v?.frame.height ?? 0)) tabs=\(tab)"
        case "help":   // help <window x> <window y>: the same handler a right-click calls
            let ok = showHelp(for: NSPoint(x: num(1), y: num(2)))
            return "HELP shown=\(Tip.isShown) ok=\(ok) text=\(Tip.lastText)"
        case "revert": revertTapped()
        case "undo": undoLooks()
        case "redo": redoLooks()
        case "save": performSave()
        case "askclose": _ = requestClose()
        case "bar": if !unsavedBar.isHidden { finishUnsaved { $0.revert() } }
        case "resync": resyncCommand()
        case "tour": startTour()
        case "tourend": endTour()
        default: break
        }
        let cs = strip.keys.filter { isCustom($0) }.sorted().joined(separator: ",")
        let l = looks[key]
        return "INTERACT key=\(key) size=\(String(format: "%.1f", Double(sizePt))) offset=\(String(format: "%.1f", Double(offsetPt))) shift=\(String(format: "%.3f", shiftFrac)) custom=[\(cs)] dirty=[\(dirtyLooks.sorted().joined(separator: ","))] group=[\(groupKeys.sorted().joined(separator: ","))] auto=[\(autoStaged.sorted().joined(separator: ","))] unsaved=\(hasUnsaved) bar=\(!unsavedBar.isHidden) tour=\(tourStep) undo=\(lookUndo.count) status=\(dialogue.text) action=\(dialogue.action ?? "-") stored=\(l.map { "\($0.size),\($0.offset)" } ?? "-") readout=\(readout.isHidden ? "off" : "on") moveMode=\(moveMode)"
    }

    func testFrames(_ c: String) {
        switch c {
        case "open": enterEditor()
        case "dup": duplicateFrame()
        case "del": deleteFrame()
        case "next": edSel = min(edSel + 1, edSeq.count - 1); frameStrip.select("\(edSel)")
        case "range": edStart = 1; edEnd = max(edSeq.count - 2, 1); dimTimeline(); refreshSave()
        case "tab1": setTab(1)
        case "move": enterMove()
        case "ghost:idle": toggleGhost("idle")
        case "ghost:walk": toggleGhost("walk")
        case "moveoff": exitMove()
        case "movenudge": offsetPt -= 14; shiftFrac += 0.9; offsetChanged = true; shiftChanged = true; fit(); refreshSave()
        case "priority": enterPriority()
        case "priswap": priOrder.swapAt(0, 3); priStack.order = priOrder.map { $0.rawValue }; refreshSave()
        case "priback": leavePriority()
        case "undo": undoEdit()
        case "redo": redoEdit()
        case "reorder": frameStrip.onReorder?(0, max(edSeq.count - 1, 0))
        case "play": startPlay()
        case "stop": stopPlay()
        case "scale": edAdj[edSel][0] = 1.5; showSelected(); refreshSave()
        case "framemove": edAdj[edSel][1] = 0.1; edAdj[edSel][2] = 0.05; showSelected(); refreshSave()
        case "save": performSaveFrames()
        case "close": closeEditor()
        default: break
        }
        framesReport = ("FRAMES pri=\(priEditing) \(priOrder.map { $0.rawValue }.joined(separator: ">")) editing=\(editing) seq=\(edSeq.count) start=\(edStart) end=\(edEnd) dirty=\(edDirty)")
    }
    var framesReport = ""

    /// `settings layout <0|1|2|frames|priority>`: every visible control's frame, whether two intersect or one leaves the studio, and where the right group's buttons sit.
    func layoutReport(_ what: String) -> String {
        if priEditing { closePriority() }
        if editing { closeEditor() }
        switch what {
        case "1": setTab(1)
        case "2": setTab(2)
        case "frames": setTab(0); enterEditor()
        case "priority": setTab(1); enterPriority()
        default: setTab(0)
        }
        needsLayout = true; layoutSubtreeIfNeeded()
        let skip: [NSView] = [eventsPanel, compass, facingLabel]
        let vs = subviews.filter { !$0.isHidden && !skip.contains($0) && $0.frame.width > 0 && !($0 is DialogueView && false) }
        var overlaps: [String] = [], outside: [String] = []
        func nm(_ v: NSView) -> String { v.accessibilityLabel() ?? String(describing: type(of: v)) }
        for (i, a) in vs.enumerated() {
            if a.frame.minX < -0.5 || a.frame.minY < -0.5 || a.frame.maxX > bounds.width + 0.5 || a.frame.maxY > bounds.height + 0.5 { outside.append(nm(a)) }
            for b in vs[(i + 1)...] where a.frame.insetBy(dx: 0.5, dy: 0.5).intersects(b.frame.insetBy(dx: 0.5, dy: 0.5)) {
                if (a === eventsPanel || b === eventsPanel) { continue }
                overlaps.append("\(nm(a))|\(nm(b))")
            }
        }
        if tab == 2, !eventsPanel.isHidden { for v in vs where v.frame.intersects(eventsPanel.frame) && !(v === dialogue) { overlaps.append("events|\(nm(v))") } }
        func x(_ v: NSView) -> String { v.isHidden ? "-" : "\(Int(v.frame.minX))" }
        return "LAYOUT what=\(what) w=\(Int(bounds.width)) h=\(Int(bounds.height)) sceneH=\(Int(sceneH)) overlaps=[\(overlaps.joined(separator: ","))] outside=[\(outside.joined(separator: ","))] groupX=\(x(groupChip)) flipX=\(x(flipChip)) actionsX=\(x(actionsButton)) resetX=\(x(bubbleReset)) revertX=\(x(revertButton)) status=\(dialogue.isHidden ? "hidden" : "shown")"
    }

    func testNumClick() -> String {
        guard let w = window else { return "nowindow" }
        let pt = sizeBar.convert(NSPoint(x: sizeBar.bounds.midX, y: 10), to: nil)
        let hit = w.contentView?.superview?.hitTest(pt)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: pt, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: pt, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
        let yy = sizeBar.convert(down.locationInWindow, from: nil).y
        sizeBar.mouseDown(with: down)
        let direct = "y=\(yy) sub=\(sizeBar.subviews.count)"
        w.sendEvent(down)
        let afterDown = "sub=\(sizeBar.subviews.count) fr=\(String(describing: w.firstResponder).prefix(40))"
        w.sendEvent(up)
        return "direct[\(direct)] afterDown[\(afterDown)] hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil") sub=\(sizeBar.subviews.count) fr=\(String(describing: w.firstResponder).prefix(60)) key=\(w.isKeyWindow) sizeBar=\(sizeBar.frame) hidden=\(sizeBar.isHidden)"
    }
    func testBubble(_ x: CGFloat, _ y: CGFloat) { bubbleDX = x; bubbleDY = y; bubbleChanged = true; placeBubble() }
    func testStep(_ d: Int) { step(d) }
    func testSnapshot(_ path: String) {
        layoutSubtreeIfNeeded()
        let w = Int(bounds.width * 2), h = Int(bounds.height * 2)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: 2, y: 2); ctx.translateBy(x: 0, y: bounds.height); ctx.scaleBy(x: 1, y: -1)
        layer?.render(in: ctx)
        if let img = ctx.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d) }
    }
    #endif
}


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
private final class DialogueView: NSView {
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
    static let tileW: CGFloat = 58, gap: CGFloat = 5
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
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.onMoved?() }
        for b in [startBracket, stopBracket] {
            b.isHidden = true; doc.addSubview(b); b.tip = b.isStart ? Tips.trimStart : Tips.trimStop
            b.onBegin = { [weak self] in self?.onTrimBegin?() }
            b.onDrag = { [weak self, weak b] x in
                guard let self, let b, let t = self.trim, !self.tiles.isEmpty else { return }
                let step = Self.tileW + Self.gap, last = self.tiles.count - 1
                var s = t.start, e = t.end
                if b.isStart { s = min(max(Int(((x - self.padX) / step).rounded()), 0), e) }
                else { e = min(max(Int(((x - self.padX - Self.tileW) / step).rounded()), s), last) }
                guard s != t.start || e != t.end else { return }
                self.trim = (s, e); self.onTrim?(s, e)
            }
        }
    }

    /// The two brackets sit on the left edge of the first played tile and the right edge of the last one.
    private func layoutBrackets() {
        guard let t = trim, !tiles.isEmpty else { startBracket.isHidden = true; stopBracket.isHidden = true; return }
        let s = min(max(t.start, 0), tiles.count - 1), e = min(max(t.end, s), tiles.count - 1), step = Self.tileW + Self.gap
        startBracket.frame = NSRect(x: padX + CGFloat(s) * step - 3, y: 0, width: TrimBracket.width, height: 50)
        stopBracket.frame = NSRect(x: padX + CGFloat(e) * step + Self.tileW - 9, y: 0, width: TrimBracket.width, height: 50)
        for b in [startBracket, stopBracket] { b.isHidden = false; doc.addSubview(b, positioned: .above, relativeTo: nil) }
    }

    /// A tile's frame in this strip's superview (nil when there is none), so something can float above it.
    func tileRect(_ i: Int) -> NSRect? {
        guard tiles.indices.contains(i), let sv = superview else { return nil }
        return doc.convert(tiles[i].view.frame, to: sv)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() { super.layout(); scroll.frame = bounds; doc.frame.size.height = bounds.height }

    func set(_ items: [(title: String, key: String, image: CGImage?)], current: String) {
        tiles.forEach { $0.view.removeFromSuperview() }
        tiles = []
        var x: CGFloat = padX
        for it in items {
            let t = FilmTile(title: it.title, image: it.image)
            t.frame = NSRect(x: x, y: 0, width: Self.tileW, height: 50)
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
            doc.addSubview(t); tiles.append((it.key, t)); x += Self.tileW + Self.gap
        }
        doc.frame = NSRect(x: 0, y: 0, width: max(x - Self.gap + padX, bounds.width), height: 50)
        select(current)
        layoutBrackets(); onMoved?()
    }

    private func drag(_ t: FilmTile, _ e: NSEvent, _ ended: Bool) {
        guard let from = tiles.firstIndex(where: { $0.view === t }) else { return }
        let x = doc.convert(e.locationInWindow, from: nil).x
        let step = Self.tileW + Self.gap
        if !ended {
            doc.addSubview(t, positioned: .above, relativeTo: nil)
            t.frame.origin.x = min(max(x - Self.tileW / 2, padX), padX + CGFloat(tiles.count - 1) * step)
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
    private let image: CGImage?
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
            let sc = min(box.width / CGFloat(img.width), box.height / CGFloat(img.height))
            let sz = NSSize(width: CGFloat(img.width) * sc, height: CGFloat(img.height) * sc)
            NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                .draw(in: NSRect(x: box.midX - sz.width / 2, y: box.maxY - sz.height, width: sz.width, height: sz.height), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        }
        if isSelected {   // selected: a clear teal frame; the one showing (red face) has the strongest, a white inner line
            teal.setStroke()
            let b = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.stroke()
            if isOn { NSColor.white.setStroke(); let w = NSBezierPath(rect: bounds.insetBy(dx: 3.5, dy: 3.5)); w.lineWidth = 1; w.stroke() }
        }
        if ghostOn { teal.setFill(); NSRect(x: 6, y: bounds.height - 16, width: bounds.width - 12, height: 2).fill() }
        if isDirty { NSColor.systemOrange.setFill(); PixelShape.block(NSRect(x: 4, y: 4, width: 7, height: 7), notch: 1).fill() }
        if isCustom { teal.setFill(); PixelShape.block(NSRect(x: bounds.width - 11, y: 4, width: 7, height: 7), notch: 1).fill(); cream.setFill(); NSRect(x: bounds.width - 9, y: 6, width: 3, height: 3).fill() }
        if fitNote != nil {   // a small amber corner square: this animation was auto-adjusted to fit the bar
            NSColor(srgbRed: 0.98, green: 0.70, blue: 0.15, alpha: 1).setFill(); PixelShape.block(NSRect(x: bounds.width - 12, y: bounds.height - 13, width: 8, height: 8), notch: 1).fill()
        }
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
        let r = v.rounded()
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
    /// The main text (the buddy's name; the whole plate on tabs that show only that).
    var stringValue = "" { didSet { needsDisplay = true; if stringValue != oldValue { onChange?() } } }
    /// Optional second part, shown after " · " (the Bubble tab: the animation whose bubble is being edited). Never cut before the name has been.
    var secondary = "" { didSet { needsDisplay = true; if secondary != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private static let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy)
    private static let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1), .kern: 1]
    private static func width(_ t: String) -> CGFloat { ceil((t as NSString).size(withAttributes: [.font: font, .kern: 1]).width) }
    private static let joiner = " · "
    /// The plate's width for its text (the name and the animation decide how long it is; the caller caps it).
    var idealWidth: CGFloat { Self.width(stringValue.uppercased() + (secondary.isEmpty ? "" : Self.joiner + secondary.uppercased())) + 22 }
    /// `s` cut with a tail ellipsis to fit `w` points.
    private static func fitted(_ s: String, _ w: CGFloat) -> String {
        if width(s) <= w { return s }
        var t = s
        while !t.isEmpty, width(t + "…") > w { t.removeLast() }
        return t.isEmpty ? "" : t + "…"
    }
    /// What is drawn for `avail` points: all of it, else the name shortened first, else the animation alone shortened.
    func shownText(in avail: CGFloat) -> String {
        let name = stringValue.uppercased(), second = secondary.uppercased()
        if second.isEmpty { return Self.fitted(name, avail) }
        let tail = Self.joiner + second
        if Self.width(name + tail) <= avail { return name + tail }
        if Self.width(tail) <= avail { return Self.fitted(name, avail - Self.width(tail)) + tail }
        return Self.fitted(second, avail)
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
    static func first(of original: String) -> CGImage? {
        let path = Shiny.resolve(original)   // normal and shiny never share an entry
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        let k = "\(path)|\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\((a?[.size] as? NSNumber)?.intValue ?? 0)"
        if let hit = images[k] { return hit }
        guard let img = loadSprite(path: path, scale: 2, height: 48)?.frames.first else { return nil }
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
