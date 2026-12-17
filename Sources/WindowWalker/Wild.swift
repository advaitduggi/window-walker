import AppKit

/// Wild encounters: a wild Pokémon turns up on the bar now and then (`WildActor`), the buddy stops and faces it, and a small strip under it says who
/// it is. For now the only thing to do is let it go. One one-shot timer, armed only while the buddy is out and awake; the wait is counted in
/// that time only. Nothing polls.
final class WildController {
    private unowned let app: AppDelegate
    private var timer: DispatchSourceTimer?      // the next spawn, or the current visitor's leaving
    private var armedAt = Date()
    private var remaining: Double?               // seconds of buddy-present time until the next spawn
    private var updatePending = false
    private(set) var visitor: WildSpecies?
    private(set) var actor: WildActor?           // the Pokémon on the bar
    private var card: NSPanel?                   // the card under it (takes clicks, never focus)
    private var departing: WildActor?            // one that is still walking off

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
        card?.orderOut(nil); card = nil
        let leaving = actor
        actor = nil
        app.walker.setFaceOff(nil)
        if fled {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { leaving?.remove() } else { departing?.remove(); departing = leaving; leaving?.flee { [weak self, weak leaving] in leaving?.remove(); if self?.departing === leaving { self?.departing = nil } } }
            app.walker.handle(.oneShot(Bubble.text("BYE"), duration: 1.5))
        } else {
            leaving?.remove(); departing?.remove(); departing = nil
        }
        changed()
    }

    // MARK: On screen

    /// Where it stands and where it comes from (screen x): a little way ahead of the buddy, on the side with more room, never inside the notch.
    private func places(on screen: NSScreen, width: CGFloat) -> (stand: CGFloat, from: CGFloat) {
        let w = app.walker!
        let sw = w.sprite.size.width
        let buddy = w.stageFrame.minX + (w.currentPosition()?.x ?? 0) + sw / 2
        let gap = sw / 2 + width / 2 + 34
        let notch = w.notchSpan().map { (screen.frame.minX + $0.l - width / 2 - 6, screen.frame.minX + $0.r + width / 2 + 6) }
        let lo = screen.frame.minX + width / 2 + 8, hi = screen.frame.maxX - width / 2 - 8
        func clear(_ x: CGFloat) -> Bool { x >= lo && x <= hi && !(notch.map { x > $0.0 && x < $0.1 } ?? false) }
        let right = screen.frame.maxX - buddy, left = buddy - screen.frame.minX
        let order: [CGFloat] = right >= left ? [1, -1] : [-1, 1]
        for side in order where clear(buddy + side * gap) {
            let stand = buddy + side * gap
            let from = stand + side * 110   // from further out, walking towards the buddy
            return (stand, clear(from) ? from : stand + side * 40)
        }
        let stand = notch.map { $0.1 } ?? screen.frame.midX   // no room beside the buddy: just right of the notch
        return (min(max(stand, lo), hi), min(stand + 110, hi))
    }

    private func overlay(_ w: NSWindow) {
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }

    private func show(_ s: WildSpecies, shiny: Bool) -> Bool {
        guard let screen = NSScreen.screens.first, let a = WildActor(pack: pack(s.name), shiny: shiny, screen: screen) else { return false }
        actor = a
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        a.prepare(maxSize: Double(spriteHeight)) { [weak self, weak a] in   // sizes first: nothing plays at a wrong size
            guard let self, let a, self.actor === a else { return }
            let p = self.places(on: screen, width: a.width)
            self.app.walker.setFaceOff(p.stand)
            a.enter(at: p.stand, from: p.from, still: still) { [weak self, weak a] in
                guard let self, let a, self.actor === a, self.card == nil else { return }
                self.showCard(s, shiny: shiny, under: a.screenX, on: screen)
                self.app.walker.handle(.oneShot(Bubble.exclaimArt, duration: 1.5))
            }
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "A wild \(s.name) appeared", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        return true
    }

    private func showCard(_ s: WildSpecies, shiny: Bool, under x: CGFloat, on screen: NSScreen) {
        let bar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        let size = NSSize(width: WildCardView.width(for: s), height: WildCardView.height)
        let cx = min(max(x - size.width / 2, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        let c = NSPanel(contentRect: NSRect(x: cx, y: screen.frame.maxY - bar - size.height - 3, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        overlay(c)
        c.level = .statusBar
        c.becomesKeyOnlyIfNeeded = true
        c.hidesOnDeactivate = false
        c.appearance = Theme.light
        let view = WildCardView(species: s, shiny: shiny, pointerX: x - cx) { [weak self] in self?.dismiss(fled: true) }
        c.contentView = view
        c.orderFrontRegardless()
        view.animateIn()
        card = c
    }

    #if SELFTEST
    /// The buddy and the visitor as they are on screen right now, 360 pt around the visitor, at 4x (presentation layers).
    func testSnapshot(_ path: String) {
        guard let a = actor, let screen = NSScreen.screens.first else { return }
        let barH = max(24, screen.frame.maxY - screen.visibleFrame.maxY) + 4, w: CGFloat = 360, x0 = a.screenX - w / 2
        guard let c = CGContext(data: nil, width: Int(w) * 4, height: Int(barH) * 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(CGColor(gray: 0.82, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w * 4, height: barH * 4))
        c.scaleBy(x: 4, y: 4); c.interpolationQuality = .none
        let bottom = screen.frame.maxY - barH
        for win in [app.walker.window as NSWindow, a.testWindow] {
            guard let l = win.contentView?.layer else { continue }
            c.saveGState()
            c.translateBy(x: win.frame.minX - x0, y: win.frame.minY - bottom)
            (l.presentation() ?? l).render(in: c)
            c.restoreGState()
        }
        if let img = c.makeImage() { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    }
    var testInfo: String {
        "presence=\(app.walker.presence) locked=\(app.locked) visitor=\(visitor?.name ?? "-") id=\(visitor?.id ?? 0) every=\(everyMinutes) armed=\(timer != nil) canSpawn=\(canSpawn) left=\(Int(remaining ?? -1)) today=\(countToday) card=\(card?.isVisible ?? false) faceOff=\(app.walker.faceOff != nil) buddyFlip=\(app.walker.spriteLayer.transform.m11 < 0 ? "left" : "right") \(actor?.testInfo ?? departing?.testInfo ?? "actor=-")"
    }
    #endif
}
