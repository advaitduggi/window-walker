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

    func windowWillClose(_ notification: Notification) {
        window?.orderOut(nil)   // gone for good: clicking the ball afterwards opens only the little panel
        window?.contentView = nil
        window?.delegate = nil
        window = nil; root = nil
        BuddyRowView.dropMemory()
    }

    /// The buddy, the size or a mood changed: redraw the stage (cheap).
    func refreshPreview() { root?.stage.reload() }
    /// Many rows depend on a change: rebuild the page showing.
    func rebuildPage() { root?.rebuild() }
    func close() { window?.close() }

    #if SELFTEST
    var stateForTest: String { root?.stateForTest ?? "closed" }
    func testSelect(_ page: String) { root?.select(page) }
    func testMood(_ m: String) { if let s = PackState(rawValue: m) { root?.stage.show(s, message: nil) } }
    func testReaction(_ i: Int) { root?.stage.testReaction(i) }
    func testFace(_ f: Int) { root?.stage.testFace(f) }
    func testShowExtra(_ n: String) { root?.stage.testShowExtra(n) }
    func testSnapshot(_ p: String) { root?.stage.testSnapshot(p) }
    var dialogueForTest: String { root?.stage.dialogueForTest ?? "" }
    #endif
}

private final class SettingsRoot: NSView {
    static let sideW: CGFloat = 176, pageW: CGFloat = 396, stageW: CGFloat = 372
    unowned let app: AppDelegate
    let stage: StageView
    private var pages: [(title: String, view: FlippedView)] = []
    private var side: [(title: String, button: SideButton)] = []
    private let scroll = NSScrollView()
    private var current = "Looks"
    override var isFlipped: Bool { true }
    override var appearance: NSAppearance? { get { Theme.light } set {} }

    init(app: AppDelegate) {
        self.app = app
        stage = StageView(app: app, frame: NSRect(x: 0, y: 0, width: Self.stageW, height: 560))
        let pad = Theme.pad
        super.init(frame: NSRect(x: 0, y: 0, width: Self.sideW + Self.pageW + Self.stageW + 2 * pad + 2 * Theme.gap + 24, height: 680))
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

    private static let order: [(String, String?, String)] = [   // title, symbol, section label
        ("Looks", "figure.walk", ""), ("Fine-tune", "slider.horizontal.3", ""), ("Wardrobe", "tshirt", ""),
        ("Reactions", "bolt", ""),
        ("Developer", "terminal", "sub"), ("Media", "music.note", "sub"), ("Mac health", "heart.text.square", "sub"),
        ("Plug & files", "externaldrive", "sub"), ("Daily life", "sun.max.fill", "sub"),
        ("Time", "clock", ""), ("Games", "gamecontroller", ""), ("More", "gearshape", ""),
    ]

    private func buildSide() {
        for (t, sym, kind) in Self.order {
            let b = SideButton(title: t, symbol: sym, indent: kind == "sub") { [weak self] in self?.select(t) }
            addSubview(b)
            side.append((t, b))
        }
    }

    func rebuild() {
        let built = app.panelPages(width: Self.pageW) { [weak self] title in self?.select(title) }
        pages = built.pages
        select(current)
    }

    func select(_ title: String) {
        guard let p = pages.first(where: { $0.title == title }) else { return }
        current = title
        for s in side { s.button.isOn = s.title == title }
        let h = max(p.view.frame.height, 10)
        p.view.frame = NSRect(x: 0, y: 0, width: Self.pageW, height: h)
        scroll.documentView = p.view
        p.view.scroll(NSPoint(x: 0, y: 0))
    }

    private func layoutAll() {
        let pad = Theme.pad, h = frame.height
        var y = pad + 22
        for s in side {
            s.button.frame = NSRect(x: pad, y: y, width: Self.sideW, height: 30)
            y += 31 + (s.title == "Wardrobe" || s.title == "Daily life" ? 8 : 0)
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
    var stateForTest: String { "page=\(current) stage=\(stage.stateForTest) pages=\(pages.count)" }
    #endif
}

private final class SideButton: NSView {
    var isOn = false { didSet { needsDisplay = true } }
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
    override func mouseDown(with event: NSEvent) { onTap() }
    override func draw(_ dirtyRect: NSRect) {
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
/// plate with a health bar and a dialogue box at the bottom ("A wild RAYQUAZA appeared!"). Opening it plays the appearing animation;
/// the chips play each of the buddy's animations, and the reaction chips show what a Mac event would make it do, with the message.
final class StageView: NSView {
    private unowned let app: AppDelegate
    private let arena = CALayer()
    private let spriteLayer = CALayer()
    private let flash = CALayer()
    private let plate = PlateView()
    private let dialogue = DialogueView()
    private var chips: [(PackState, ChipButton)] = []
    private var reactionChips: [ChipButton] = []
    private var extraChips: [(String, ChipButton)] = []
    private var extrasFor: String?
    private var stageSpeed = 1.0
    private var speedChips: [(Double, ChipButton)] = []
    private let speedLabel = NSTextField(labelWithString: "Animation speed")
    private var extra: String?   // a pack's other animation showing (Attack, Rotate, ...) instead of a mood
    private var mood: PackState = .walk
    private lazy var facing = app.walkFacing == 2 ? 7 : app.walkFacing   // 7 = the 3/4 view looking at you (down-left), 0 front, 1...6 around (SpriteCollab's rows)
    private let turnLeft = CircleButton(symbol: "arrow.counterclockwise", label: "Turn left") {}
    private let turnRight = CircleButton(symbol: "arrow.clockwise", label: "Turn right") {}
    private let facingLabel = NSTextField(labelWithString: "")
    private var showing = ""
    private var typer: Timer?
    private var started = false
    override var isFlipped: Bool { true }

    private static let reactions: [(title: String, mood: PackState, text: String)] = [
        ("Build passed", .cheer, "%@ cheered! The build passed!"),
        ("Build failed", .sad, "%@ is sad. The build failed..."),
        ("Drive pulled", .pain, "Ouch! %@ was hurt! A drive was pulled out!"),
        ("Low battery", .sad, "%@ is getting tired. Battery is low!"),
        ("Claude waits", .idle, "%@ is waiting for you. Claude needs an answer!"),
        ("Music", .dance, "%@ is dancing to the music!"),
        ("Bedtime", .sleep, "%@ is fast asleep. Zzz..."),
    ]

    init(app: AppDelegate, frame: NSRect) {
        self.app = app
        super.init(frame: frame)
        wantsLayer = true
        arena.cornerRadius = 14; arena.cornerCurve = .continuous; arena.masksToBounds = true
        arena.borderWidth = 2; arena.borderColor = NSColor(srgbRed: 0.25, green: 0.22, blue: 0.3, alpha: 1).cgColor
        layer?.addSublayer(arena)
        spriteLayer.magnificationFilter = .nearest
        spriteLayer.minificationFilter = .nearest
        flash.backgroundColor = NSColor.white.cgColor
        flash.opacity = 0
        addSubview(plate); addSubview(dialogue)
        let turn = { [weak self] (d: Int) in guard let self else { return }; self.facing = (self.facing + d + 8) % 8; self.app.setWalkFacing(self.facing); self.show(self.mood, message: nil) }
        turnLeft.onTap = { turn(-1) }; turnRight.onTap = { turn(1) }
        facingLabel.font = .systemFont(ofSize: 11); facingLabel.textColor = Theme.inkSoft; facingLabel.alignment = .center
        addSubview(turnLeft); addSubview(turnRight); addSubview(facingLabel)
        for s in PackState.allCases {
            let name = ["walk": "Walk", "idle": "Idle", "sleep": "Sleep", "cheer": "Hop", "sad": "Hurt", "pain": "Pain", "work": "Charge", "dance": "Dance"][s.rawValue]   /* SpriteCollab's own names */ ?? s.rawValue
            let c = ChipButton(title: name, on: false) { [weak self] in if self?.has(s) == true { self?.show(s, message: nil) } }
            addSubview(c); chips.append((s, c))
        }
        speedLabel.font = .systemFont(ofSize: 11); speedLabel.textColor = Theme.inkSoft
        addSubview(speedLabel)
        for (v, name) in [(0.25, "¼×"), (0.5, "½×"), (1.0, "1×"), (2.0, "2×")] {
            let c = ChipButton(title: name, on: v == 1.0) { [weak self] in
                guard let self else { return }
                self.stageSpeed = v
                for (sv, sc) in self.speedChips { sc.isOn = sv == v }
                self.spriteLayer.speed = Float(v)
            }
            addSubview(c); speedChips.append((v, c))
        }
        for r in Self.reactions {
            let c = ChipButton(title: r.title, on: false) { [weak self] in if self?.canReact(r.mood) == true { self?.react(r.mood, r.text) } }
            addSubview(c); reactionChips.append(c)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Whether this buddy has art for a mood (a plain sprite only has its walk picture; sleep always works, lying on its side).
    private func has(_ s: PackState) -> Bool {
        guard s != .walk, s != .sleep else { return true }
        guard let path = app.spritePath else { return false }
        let v = packVariants(of: path)
        return v[s] != nil
    }

    /// Reactions may fall back (pain -> hurt art); the chips for single animations may not.
    private func canReact(_ s: PackState) -> Bool { has(s) || (s == .pain && has(.sad)) }

    /// Greys out the chips for animations this buddy does not have, so every enabled chip plays something.
    private func dimMissing() {
        for (st, c) in chips { c.isHidden = !has(st) }   // only the animations this buddy really has
        for (i, c) in reactionChips.enumerated() { c.alphaValue = canReact(Self.reactions[i].mood) ? 1 : 0.35 }
    }

    private var buddyName: String { app.spritePath.map { spriteDisplayName($0) } ?? "BUDDY" }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { typer?.invalidate(); typer = nil; return }
        if !started { started = true; layout(); appear() }
    }

    private let sceneH: CGFloat = 250, dialogH: CGFloat = 62

    override func layout() {
        super.layout()
        let w = bounds.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        arena.frame = CGRect(x: 0, y: 0, width: w, height: sceneH)
        flash.frame = arena.bounds
        paintArena()
        placeSprite()
        CATransaction.commit()
        plate.frame = NSRect(x: 10, y: 14, width: 158, height: 44)
        dialogue.frame = NSRect(x: 0, y: sceneH + 8, width: w, height: dialogH)
        let by = sceneH + dialogH + 20
        turnLeft.frame.origin = NSPoint(x: 0, y: by); turnRight.frame.origin = NSPoint(x: w - turnRight.frame.width, y: by)
        facingLabel.frame = NSRect(x: turnLeft.frame.width + 6, y: by + (turnLeft.frame.height - 16) / 2, width: w - 2 * (turnLeft.frame.width + 6), height: 16)
        var y = by + turnLeft.frame.height + 12
        func flow(_ list: [ChipButton]) {
            var x: CGFloat = 0
            for c in list {
                if x + c.frame.width > w { x = 0; y += 31 }
                c.frame.origin = NSPoint(x: x, y: y); x += c.frame.width + 6
            }
            y += 31
        }
        flow(chips.map { $0.1 }.filter { !$0.isHidden })
        if !extraChips.isEmpty { y += 4; flow(extraChips.map { $0.1 }) }
        y += 10
        flow(reactionChips)
        y += 4
        speedLabel.frame = NSRect(x: 0, y: y + 6, width: 100, height: 16)
        var sx: CGFloat = 104
        for (_, c) in speedChips { c.frame.origin = NSPoint(x: sx, y: y); sx += c.frame.width + 6 }
    }

    private func paintArena() {
        arena.sublayers = nil
        let w = arena.bounds.width, h = arena.bounds.height
        let sky = CAGradientLayer()   // striped sunset: bands of orange and red, hard edges like the old scenes
        sky.frame = arena.bounds
        var cols: [CGColor] = [], locs: [NSNumber] = []
        let n = 9
        for i in 0..<n {
            let f = CGFloat(i) / CGFloat(n)
            let c = i % 2 == 0 ? NSColor(srgbRed: 0.95, green: 0.62 - 0.1 * f, blue: 0.32, alpha: 1) : NSColor(srgbRed: 0.90, green: 0.45 - 0.1 * f, blue: 0.27, alpha: 1)
            cols += [c.cgColor, c.cgColor]; locs += [NSNumber(value: Double(f)), NSNumber(value: Double(f + 1 / CGFloat(n)))]
        }
        sky.colors = cols; sky.locations = locs
        sky.startPoint = CGPoint(x: 0.1, y: 0); sky.endPoint = CGPoint(x: 0.4, y: 1)
        arena.addSublayer(sky)
        let ground = CALayer()
        ground.frame = CGRect(x: 0, y: h * 0.78, width: w, height: h * 0.22)
        ground.backgroundColor = NSColor(srgbRed: 0.45, green: 0.30, blue: 0.22, alpha: 0.55).cgColor
        arena.addSublayer(ground)
        func platform(cx: CGFloat, cy: CGFloat, pw: CGFloat) {
            let ph = pw * 0.30
            func e(_ dy: CGFloat, _ k: CGFloat, _ c: NSColor) {
                let l = CAShapeLayer()
                l.path = CGPath(ellipseIn: CGRect(x: cx - pw * k / 2, y: cy + dy - ph * k / 2, width: pw * k, height: ph * k), transform: nil)
                l.fillColor = c.cgColor; arena.addSublayer(l)
            }
            e(6, 1, NSColor(srgbRed: 0.28, green: 0.38, blue: 0.22, alpha: 1))
            e(0, 1, NSColor(srgbRed: 0.93, green: 0.95, blue: 0.80, alpha: 1))     // pale rim
            e(0, 0.92, NSColor(srgbRed: 0.45, green: 0.68, blue: 0.30, alpha: 1))
            e(-1, 0.7, NSColor(srgbRed: 0.55, green: 0.78, blue: 0.36, alpha: 1))
            for i in 0..<7 {   // grass tufts
                let t = CALayer(); t.bounds = CGRect(x: 0, y: 0, width: 3, height: 5)
                t.position = CGPoint(x: cx - pw * 0.4 + CGFloat(i) * pw * 0.13, y: cy + (i % 2 == 0 ? 4 : -2) + ph * 0.1)
                t.backgroundColor = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.2, alpha: 1).cgColor
                arena.addSublayer(t)
            }
        }
        platform(cx: w * 0.64, cy: h * 0.64, pw: w * 0.58)   // the buddy's
        spriteLayer.removeFromSuperlayer()
        arena.addSublayer(spriteLayer)
        arena.addSublayer(flash)
    }

    private func placeSprite() {
        let w = arena.bounds.width, h = arena.bounds.height
        spriteLayer.position = CGPoint(x: w * 0.64, y: h * 0.64 - spriteLayer.bounds.height / 2 + 8)   // feet on the platform
    }

    /// The same scale for every mood: taken from the walk picture, so switching animation never changes the buddy's size.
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

    private func scale(for walk: Sprite) -> CGFloat {
        let target = sceneH * 0.42
        let raw = target / max(walk.size.height, 1)
        return raw >= 2 ? raw.rounded(.down) : max(raw, 0.5)
    }

    /// Plays a mood. `message` is the dialogue line (nil = a plain description).
    /// One chip per extra animation the pack has (SpriteCollab's Attack, Strike, Shoot, Emit, Swing, Double, Rotate, Appeal, ...).
    private func rebuildExtras() {
        guard extrasFor != app.spritePath || extraChips.isEmpty && extrasFor == nil else { return }
        extrasFor = app.spritePath
        extraChips.forEach { $0.1.removeFromSuperview() }
        extraChips = []
        for n in app.packExtras(for: app.spritePath).keys.sorted() where n != "Hop" && n != "Charge" {   // those two are mood chips already
            let c = ChipButton(title: n, on: false) { [weak self] in self?.show(self?.mood ?? .walk, message: "\(self?.buddyName.uppercased() ?? "") used \(n)!", extra: n, flashIt: false) }
            addSubview(c); extraChips.append((n, c))
        }
    }

    func show(_ s: PackState, message: String?, extra named: String? = nil, flashIt: Bool = false) {
        guard let walker = app.walker else { return }
        rebuildExtras()
        mood = s
        extra = named
        for (n, c) in extraChips { c.isOn = n == named }
        dimMissing()
        for (st, c) in chips { c.isOn = st == s && named == nil }
        let walk = walker.sprite
        var sprite = walk
        var note = ""
        if s != .walk {
            if let loader = walker.packLoader {
                if let own = loader(s) ?? (s == .pain ? loader(.sad) : nil) { sprite = own }
                else { note = s == .sleep ? "lies down on its side" : "has no \(s.rawValue) art, so it keeps its walk picture" }
            } else { note = s == .sleep ? "lies down on its side" : "only has a walk picture" }
        }
        // The angled art of the pack (3/4 view by default): the same mood at the chosen facing, else the side-on picture.
        var angled = false
        if let n = named, let sp = walker.extraLoader?(n) { sprite = sp; note = "" }
        else if let path = app.spritePath, !packVariants(of: path).isEmpty, facing != 2 {
            let dirURL = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
            let name = ((s == .walk || s == .idle || facing == 7) ? s.rawValue : "walk") + "-\(facing).gif"
            let f = dirURL.appendingPathComponent(name).path
            if FileManager.default.fileExists(atPath: f), let a = loadSprite(path: f, scale: app.scale, height: spriteHeight) { sprite = a; angled = true }
        }
        facingLabel.stringValue = ["Front", "3/4 right", "Side (right)", "3/4 back right", "Back", "3/4 back left", "Side (left)", "3/4 left"][facing] + (angled || facing == 2 ? "" : " · no angled art, side view shown")
        // Every animation is drawn with the creature the same size: each picture is scaled so that its content (the opaque part, over its
        // frames) is as tall as the walk picture's, whatever its canvas, so a lunge or a hop never looks bigger or smaller.
        let kWalk = sceneH * 0.42 / CGFloat(max(walk.frames[0].height, 1))
        let refH = Self.contentHeight(of: walk), thisH = Self.contentHeight(of: sprite)
        let k = thisH > 0 && refH > 0 ? CGFloat(refH) * kWalk / CGFloat(thisH) : kWalk
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: CGFloat(sprite.frames[0].width) * k, height: CGFloat(sprite.frames[0].height) * k)
        spriteLayer.contentsScale = 1
        spriteLayer.speed = Float(stageSpeed)
        spriteLayer.removeAllAnimations()
        spriteLayer.contents = sprite.frames.first
        if let a = frameAnimation(for: sprite) { spriteLayer.add(a, forKey: "frames") }
        var t = CATransform3DIdentity
        // Flip Direction applies to every view, so the stage always shows the buddy the way the bar does; a left view without its own
        // art is the right view mirrored.
        let mirrored = walker.flipped != (facing == 6 && !angled)
        if mirrored { t = CATransform3DMakeScale(-1, 1, 1) }
        if s == .sleep && (walker.packLoader == nil || !note.isEmpty) { t = CATransform3DRotate(t, .pi / 2, 0, 0, 1) }
        spriteLayer.transform = t
        if s == .dance || s == .cheer {
            let hop = CABasicAnimation(keyPath: "transform.translation.y")
            hop.fromValue = 0; hop.toValue = -8; hop.duration = 0.3; hop.autoreverses = true; hop.repeatCount = .infinity
            spriteLayer.add(hop, forKey: "hop")
        }
        if s == .sleep {
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 0.7; breathe.toValue = 1; breathe.duration = 1.6; breathe.autoreverses = true; breathe.repeatCount = .infinity
            spriteLayer.add(breathe, forKey: "breathe")
        }
        showing = "\(s.rawValue) angled=\(angled) facing=\(facing) frames=\(sprite.frames.count) note=\(!note.isEmpty) w=\(Int(spriteLayer.bounds.width)) h=\(Int(spriteLayer.bounds.height))"
        plate.set(name: buddyName.uppercased(), mood: s)
        let line = message ?? "\(buddyName.uppercased()) \(note.isEmpty ? Self.describe(s) : note)."
        say(line)
        layout()
        if flashIt { burst() }
    }

    private static func describe(_ s: PackState) -> String {
        switch s {
        case .walk: return "is walking"; case .idle: return "is standing by"; case .sleep: return "is asleep"
        case .cheer: return "is happy"; case .sad: return "is sad"; case .pain: return "is hurt"
        case .work: return "is hard at work"; case .dance: return "is dancing"
        }
    }

    private func react(_ m: PackState, _ text: String) {
        show(m, message: String(format: text, buddyName.uppercased()), flashIt: false)
        if let w = app.walker { w.react(m, seconds: 3) }   // and the real buddy on the bar does it too
    }

    /// The summoning: a white flash, the buddy grows out of the light and the dialogue announces it.
    private func appear() {
        show(.walk, message: "A wild \(buddyName.uppercased()) appeared!", flashIt: true)
    }

    private func burst() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let f = CAKeyframeAnimation(keyPath: "opacity")
        f.values = [0, 1, 0.2, 0.8, 0]; f.keyTimes = [0, 0.2, 0.45, 0.6, 1]; f.duration = 0.6
        flash.add(f, forKey: "flash")
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.05, 1.25, 0.95, 1]; pop.keyTimes = [0, 0.5, 0.75, 1]; pop.duration = 0.55
        spriteLayer.add(pop, forKey: "pop")
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = arena.bounds.width * 0.64 + 60; slide.toValue = arena.bounds.width * 0.64; slide.duration = 0.45
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        spriteLayer.add(slide, forKey: "slide")
    }

    /// Types the dialogue line out letter by letter (a short-lived timer that exists only while the window is open and a line is typing).
    private func say(_ text: String) {
        typer?.invalidate()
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

    /// The buddy or its size changed: show the current mood again.
    func reload() { if started { show(mood, message: nil, extra: nil) } }

    #if SELFTEST
    var stateForTest: String { showing }
    var dialogueForTest: String { dialogue.text }
    func testFace(_ f: Int) { facing = f; app.setWalkFacing(f); show(mood, message: nil) }
    func testShowExtra(_ n: String) { show(mood, message: nil, extra: n) }
    func testSnapshot(_ path: String) {
        layoutSubtreeIfNeeded()
        let w = Int(bounds.width * 2), h = Int(bounds.height * 2)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: 2, y: 2); ctx.translateBy(x: 0, y: bounds.height); ctx.scaleBy(x: 1, y: -1)
        layer?.render(in: ctx)
        if let img = ctx.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d) }
    }
    func testReaction(_ i: Int) { if Self.reactions.indices.contains(i) { react(Self.reactions[i].mood, Self.reactions[i].text) } }
    #endif
}

/// The name plate: name, level and a health bar.
private final class PlateView: NSView {
    private var name = "", moodText = ""
    override var isFlipped: Bool { true }
    func set(name: String, mood: PackState) { self.name = name; moodText = mood.rawValue; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let box = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.96, green: 0.95, blue: 0.86, alpha: 0.97).setFill(); box.fill()
        NSColor(srgbRed: 0.25, green: 0.22, blue: 0.30, alpha: 1).setStroke(); box.lineWidth = 2; box.stroke()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor(srgbRed: 0.2, green: 0.18, blue: 0.24, alpha: 1)]
        (String(name.prefix(12)) as NSString).draw(at: NSPoint(x: 10, y: 5), withAttributes: attrs)
        ("Lv5" as NSString).draw(at: NSPoint(x: r.width - 30, y: 5), withAttributes: attrs)
        let bar = NSRect(x: 34, y: 26, width: r.width - 48, height: 7)
        NSColor(srgbRed: 0.3, green: 0.3, blue: 0.33, alpha: 1).setFill(); NSBezierPath(roundedRect: bar, xRadius: 3.5, yRadius: 3.5).fill()
        let hp: CGFloat = moodText == "pain" ? 0.3 : moodText == "sad" ? 0.55 : 1
        (hp > 0.5 ? NSColor(srgbRed: 0.3, green: 0.8, blue: 0.35, alpha: 1) : NSColor(srgbRed: 0.95, green: 0.7, blue: 0.2, alpha: 1)).setFill()
        NSBezierPath(roundedRect: NSRect(x: bar.minX + 1, y: bar.minY + 1, width: (bar.width - 2) * hp, height: bar.height - 2), xRadius: 2.5, yRadius: 2.5).fill()
        ("HP" as NSString).draw(at: NSPoint(x: 10, y: 23), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold), .foregroundColor: NSColor(srgbRed: 0.9, green: 0.5, blue: 0.2, alpha: 1)])
    }
}

/// The dialogue box under the scene: dark frame, white inner box, monospaced text.
private final class DialogueView: NSView {
    var text = "" { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        NSColor(srgbRed: 0.35, green: 0.40, blue: 0.45, alpha: 1).setFill(); outer.fill()
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 5), xRadius: 7, yRadius: 7)
        NSColor(srgbRed: 0.98, green: 0.98, blue: 0.96, alpha: 1).setFill(); inner.fill()
        NSColor(srgbRed: 0.7, green: 0.2, blue: 0.2, alpha: 1).setStroke(); inner.lineWidth = 2; inner.stroke()
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping
        (text as NSString).draw(in: bounds.insetBy(dx: 16, dy: 12),
            withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0.18, green: 0.16, blue: 0.2, alpha: 1), .paragraphStyle: p])
    }
}
