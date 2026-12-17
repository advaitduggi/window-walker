import AppKit

/// Wild encounters, stage E3: a wild Pokémon turns up on the bar now and then. For now it stands there as a still picture with a small card
/// under it, and the only thing to do is let it go. One one-shot timer, armed only while the buddy is out and awake; the wait is counted in
/// that time only. Nothing polls.
final class WildController {
    private unowned let app: AppDelegate
    private var timer: DispatchSourceTimer?      // the next spawn, or the current visitor's leaving
    private var armedAt = Date()
    private var remaining: Double?               // seconds of buddy-present time until the next spawn
    private var updatePending = false
    private(set) var visitor: WildSpecies?
    private var spot: NSWindow?                  // the picture on the bar (click-through)
    private var card: NSPanel?                   // the card under it (takes clicks, never focus)

    static let minGap = 600.0, stay = 180.0, perDay = 8

    init(app: AppDelegate) { self.app = app }

    /// Minutes between visits on average; 0 = off.
    var everyMinutes: Int {
        Int(stored(app.defaults.object(forKey: "wildEvery"), 0...240, 90))
    }
    func setEvery(_ minutes: Int) {
        app.defaults.set(minutes, forKey: "wildEvery")
        if visitor == nil { timer?.cancel(); timer = nil; remaining = nil }
        if minutes == 0 { dismiss(fled: false) }
        changed()
    }

    // MARK: When

    /// A visitor may stay: the buddy is out, awake and settled, and nothing hides the bar.
    private var canStay: Bool {
        guard app.enabled, !app.locked, !app.meeting else { return false }
        switch app.walker.presence { case .walking, .standing, .strolling: return true; default: return false }
    }
    private var canSpawn: Bool { canStay && everyMinutes > 0 && app.focusPhase == .idle }

    /// Something about the buddy changed. Coalesced to one look on the next main-queue turn (it is called from inside layout and state changes).
    func changed() {
        guard !updatePending else { return }
        updatePending = true
        DispatchQueue.main.async { [weak self] in self?.updatePending = false; self?.update() }
    }

    private func update() {
        if visitor != nil {
            if !canStay { dismiss(fled: false) }   // no penalty: the species stays out only by the usual no-repeat rule
            return
        }
        if canSpawn {
            guard timer == nil else { return }
            let wait = remaining ?? draw()
            remaining = wait; armedAt = Date()
            timer = Scheduler.timer(wait, owner: "Wild.spawn") { [weak self] in self?.timer = nil; self?.remaining = nil; self?.spawnDue() }
        } else if timer != nil {
            timer?.cancel(); timer = nil
            if let r = remaining { remaining = max(1, r - Date().timeIntervalSince(armedAt)) }
        }
    }

    /// Random (exponential) around the chosen mean, never sooner than the minimum gap.
    private func draw() -> Double {
        let mean = Double(everyMinutes) * 60
        return max(Self.minGap, -log(1 - Double.random(in: 0..<1)) * mean)
    }

    private var today: String { let c = Calendar.current.dateComponents([.year, .month, .day], from: Date()); return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)" }
    private var countToday: Int { app.defaults.string(forKey: "wildDay") == today ? app.defaults.integer(forKey: "wildCount") : 0 }

    private func spawnDue() {
        guard canSpawn else { return changed() }
        guard countToday < Self.perDay, spawn() else {   // enough for today, or nothing to spawn: look again later
            remaining = 3600; return changed()
        }
        app.defaults.set(today, forKey: "wildDay"); app.defaults.set(countToday + 1, forKey: "wildCount")
    }

    // MARK: Who

    private func pack(_ name: String) -> URL {
        Pokedex.folderURL().appendingPathComponent(String(name.map { "/:\\".contains($0) ? "-" : $0 }))
    }

    /// Picks and shows one (`id`: that species, for the URL hook). False when nothing can be shown.
    @discardableResult
    func spawn(id: Int? = nil) -> Bool {
        guard visitor == nil, canStay else { return false }
        let fm = FileManager.default
        let all = EncounterData.species(in: Pokedex.folderURL())
        defer { EncounterData.reset() }
        let history = SpawnHistory(app.defaults.array(forKey: "wildHistory") as? [Int] ?? [])
        let pick: WildSpecies?
        if let id { pick = all.first { $0.id == id } }
        else {
            var excluding = Set(all.filter { !fm.fileExists(atPath: pack($0.name).appendingPathComponent("walk.gif").path) }.map(\.id))
            if let p = app.spritePath, let mine = app.speciesID(p) { excluding.insert(mine) }
            var rng = SystemRandomNumberGenerator()
            pick = Spawner.roll(all, history: history, excluding: excluding, using: &rng)
        }
        guard let s = pick else { return false }
        let shiny = Int.random(in: 0..<max(1, Int(stored(app.defaults.object(forKey: "shinyOdds"), 1...4096, 512)))) == 0
        guard show(s, shiny: shiny) else { return false }
        var h = history; h.add(s.id)
        app.defaults.set(h.ids, forKey: "wildHistory")
        visitor = s
        app.dex.addEncounter(s.id)
        timer?.cancel()
        timer = Scheduler.timer(Self.stay, owner: "Wild.stay") { [weak self] in self?.timer = nil; self?.dismiss(fled: true) }
        app.walker.handle(.oneShot(Bubble.exclaimArt, duration: 1.5))
        return true
    }

    /// Takes it off the bar. `fled` (it left by itself or was let go) says goodbye with a bubble.
    func dismiss(fled: Bool) {
        guard visitor != nil else { return }
        #if SELFTEST
        WWLog.write("wild", "dismiss fled=\(fled) presence=\(app.walker.presence) locked=\(app.locked) enabled=\(app.enabled) meeting=\(app.meeting) visible=\(app.walker.window.isVisible)")
        #endif
        visitor = nil
        timer?.cancel(); timer = nil
        spot?.orderOut(nil); spot = nil
        card?.orderOut(nil); card = nil
        if fled { app.walker.handle(.oneShot(Bubble.text("BYE"), duration: 1.5)) }
        changed()
    }

    // MARK: On screen

    /// The picture's first frame, facing left (towards the buddy's side of the bar).
    private func picture(_ name: String, shiny: Bool) -> (image: CGImage, mirrored: Bool)? {
        var dir = pack(name)
        if shiny, FileManager.default.fileExists(atPath: dir.appendingPathComponent("shiny/walk.gif").path) { dir.appendPathComponent("shiny") }
        for (file, mirrored) in [("angles/walk-6.gif", false), ("walk.gif", true)] {
            if let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(file) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) { return (img, mirrored) }
        }
        return nil
    }

    private func overlay(_ w: NSWindow) {
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }

    private func show(_ s: WildSpecies, shiny: Bool) -> Bool {
        guard let screen = NSScreen.screens.first, let art = picture(s.name, shiny: shiny) else { return false }
        let bar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        let h = min(CGFloat(spriteHeight), bar), w = max(36, h * CGFloat(art.image.width) / CGFloat(max(art.image.height, 1)) + 8)
        // Right of the notch (or the middle), somewhere in the first two thirds of what is left so the card stays on screen.
        let left = max(app.walker.notchSpan().map { screen.frame.minX + $0.r + 20 } ?? screen.frame.midX, screen.frame.minX + 20)
        let x = CGFloat.random(in: left...max(left + 1, left + (screen.frame.maxX - left - 260) * 0.66))

        let p = OverlayWindow(contentRect: NSRect(x: x, y: screen.frame.maxY - bar, width: w, height: h), styleMask: .borderless, backing: .buffered, defer: false)
        overlay(p)
        p.ignoresMouseEvents = true
        p.level = .statusBar
        let v = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        v.wantsLayer = true
        if let root = v.layer { WildSpot.build(in: root, size: v.bounds.size, art: art.image, mirrored: art.mirrored) }
        p.contentView = v
        p.orderFrontRegardless()
        spot = p

        let size = NSSize(width: WildCardView.width(for: s), height: WildCardView.height)
        let cx = min(max(x + w / 2 - 28, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        let c = NSPanel(contentRect: NSRect(x: cx, y: screen.frame.maxY - bar - size.height, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        overlay(c)
        c.level = .statusBar
        c.becomesKeyOnlyIfNeeded = true
        c.hidesOnDeactivate = false
        c.appearance = Theme.light
        let view = WildCardView(species: s, shiny: shiny, pointerX: x + w / 2 - cx) { [weak self] in self?.dismiss(fled: true) }
        c.contentView = view
        c.orderFrontRegardless()
        view.animateIn()
        card = c
        NSAccessibility.post(element: c, notification: .announcementRequested, userInfo: [.announcement: "A wild \(s.name) appeared", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        return true
    }

    #if SELFTEST
    /// Draws a species' strip and its picture-in-grass to PNGs, without the bar (no screen-capture permission needed).
    func testRender(_ id: Int, _ path: String) {
        let all = EncounterData.species(in: Pokedex.folderURL())
        guard let s = all.first(where: { $0.id == id }), let art = picture(s.name, shiny: false) else { return }
        let v = WildCardView(species: s, shiny: false, pointerX: 28) {}
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        let size = NSSize(width: 44, height: 32), root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        WildSpot.build(in: root, size: size, art: art.image, mirrored: art.mirrored)
        root.sublayers?.forEach { $0.removeAllAnimations() }
        if let c = CGContext(data: nil, width: 176, height: 128, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            c.scaleBy(x: 4, y: 4); c.interpolationQuality = .none
            root.render(in: c)
            if let img = c.makeImage() { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + ".spot.png")) }
        }
    }
    var testInfo: String {
        "presence=\(app.walker.presence) locked=\(app.locked) visitor=\(visitor?.name ?? "-") id=\(visitor?.id ?? 0) every=\(everyMinutes) armed=\(timer != nil) canSpawn=\(canSpawn) left=\(Int(remaining ?? -1)) today=\(countToday) shown=\(spot?.isVisible ?? false) card=\(card?.isVisible ?? false)"
    }
    #endif
}
