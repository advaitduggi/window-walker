import AppKit
import IOKit.ps

/// Wild encounters: now and then a wild Pokémon walks onto the bar (`WildActor`), the buddy stops and faces it, and a small box under it lets you
/// fight it, catch it or run (`BattleCard`, `BattleFlow`). Everything is one-shot timers armed only while the buddy is out and awake; nothing polls.
final class WildController {
    unowned let app: AppDelegate
    private var timer: DispatchSourceTimer?      // the next spawn, or the current visitor's leaving
    private var armedAt = Date()
    private var remaining: Double?               // seconds of buddy-present time until the next spawn
    private var updatePending = false
    private(set) var visitor: WildSpecies?
    private(set) var actor: WildActor?           // the Pokémon on the bar
    private var departing: WildActor?            // one that is still walking off
    private(set) var card: BattlePanel?          // the box under it (takes clicks, keys only after one; never brings the app forward)
    var box: BattleCardView? { card?.contentView as? BattleCardView }
    private(set) var shiny = false
    var fight: Fight?                            // the battle in progress (BattleFlow.swift)
    var lastChance: DispatchSourceTimer?         // the window to catch a fallen one
    static let chanceSeconds = 8.0
    var token = 0                                // bumps when a visit ends: a delayed step of an older one does nothing

    static let minGap = 600.0, perDay = 8, fightStay = 600.0

    init(app: AppDelegate) { self.app = app }

    // MARK: Settings

    /// Minutes between visits on average; 0 = off.
    var everyMinutes: Int { Int(stored(app.defaults.object(forKey: "wildEvery"), 0...240, 90)) }
    /// How long one waits before it leaves, in minutes.
    var stayMinutes: Int { Int(stored(app.defaults.object(forKey: "wildStay"), 1...10, 3)) }
    var onlyNew: Bool { app.defaults.bool(forKey: "wildOnlyNew") }
    var habitatOn: Bool { app.defaults.object(forKey: "wildHabitat") == nil || app.defaults.bool(forKey: "wildHabitat") }

    func setEvery(_ minutes: Int) {
        app.defaults.set(minutes, forKey: "wildEvery")
        if visitor == nil { timer?.cancel(); timer = nil; remaining = nil }
        if minutes == 0 { dismiss(fled: false) }
        changed()
    }
    func setStay(_ minutes: Int) { app.defaults.set(minutes, forKey: "wildStay") }
    func setOnlyNew(_ on: Bool) { app.defaults.set(on, forKey: "wildOnlyNew") }
    func setHabitat(_ on: Bool) { app.defaults.set(on, forKey: "wildHabitat") }
    var legendaryOn: Bool { app.defaults.object(forKey: "wildLegendary") == nil || app.defaults.bool(forKey: "wildLegendary") }
    func setDodge(_ on: Bool) { app.defaults.set(on, forKey: "wildDodge") }
    func setLegendary(_ on: Bool) { app.defaults.set(on, forKey: "wildLegendary") }
    /// One visit in this many is a legendary (`defaults write … wildLegendOdds -int 1` to see one).
    var legendOdds: Int { Int(stored(app.defaults.object(forKey: "wildLegendOdds"), 1...10000, 100)) }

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
            if !canStay || (actor.map { $0.screenFrame != NSScreen.screens.first?.frame } ?? false) { dismiss(fled: false) }   // no penalty
            else if app.walker.faceOff != nil { actor?.placeBuddy(buddyX) }   // something moved your buddy: its grass goes with it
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

    /// After a lost fight the next one is at least 20 minutes of buddy time away.
    func holdOff() { timer?.cancel(); timer = nil; remaining = max(1200, draw()) }

    private var today: String { let c = Calendar.current.dateComponents([.year, .month, .day], from: Date()); return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)" }
    private var countToday: Int { app.defaults.string(forKey: "wildDay") == today ? app.defaults.integer(forKey: "wildCount") : 0 }

    private func spawnDue() {
        guard canSpawn else { return changed() }
        guard countToday < Self.perDay, spawn() else {   // enough for today, or nothing to spawn: look again later
            remaining = 3600; return changed()
        }
        app.defaults.set(today, forKey: "wildDay"); app.defaults.set(countToday + 1, forKey: "wildCount")
    }

    /// The visit's one timer: it leaves when it fires. A fight gives it ten minutes from your last move.
    func stayFor(_ seconds: Double) {
        timer?.cancel()
        timer = Scheduler.timer(seconds, owner: "Wild.stay") { [weak self] in self?.timer = nil; self?.dismiss(fled: true) }
    }

    // MARK: Who

    private func pack(_ name: String) -> URL {
        Pokedex.folderURL().appendingPathComponent(String(name.map { "/:\\".contains($0) ? "-" : $0 }))
    }

    /// What the Mac is doing tilts which types turn up (never more than 3x, so rarity still rules).
    private func habitat() -> (WildSpecies) -> Double {
        guard habitatOn else { return { _ in 1 } }
        var types: [String: Double] = [:]
        func boost(_ list: [String], _ by: Double) { for t in list { types[t] = (types[t] ?? 1) * by } }
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) == kIOPSACPowerValue { boost(["electric", "steel"], 1.5) }
        if app.skyPhase() == .night || app.skyPhase() == .dusk { boost(["ghost", "dark", "psychic"], 2) }
        if app.walker.musicOn { boost(["normal", "fairy"], 2) }
        if app.walker.claude == .working || app.walker.buildTool != nil { boost(["psychic", "fire", "fighting"], 2) }
        if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { boost(["fire"], 3) }
        return { s in min(3, s.types.map { types[$0] ?? 1 }.max() ?? 1) }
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
            if onlyNew { excluding.formUnion(app.dex.caught.keys) }
            var rng = SystemRandomNumberGenerator()
            let rare = legendaryOn && Int.random(in: 0..<legendOdds) == 0 ? Spawner.rollLegendary(all, history: history, excluding: excluding, using: &rng) : nil
            pick = rare ?? Spawner.roll(all, history: history, excluding: excluding, boost: habitat(), using: &rng)
        }
        guard let s = pick else { return false }
        let lucky = Int.random(in: 0..<max(1, Int(stored(app.defaults.object(forKey: "shinyOdds"), 1...4096, 512)))) == 0
        guard show(s, shiny: lucky) else { return false }
        var h = history; h.add(s.id)
        app.defaults.set(h.ids, forKey: "wildHistory")
        visitor = s
        shiny = lucky
        app.dex.addEncounter(s.id)
        stayFor(Double(stayMinutes) * 60 * (s.legendary || s.mythical ? 2 : 1))   // a legendary waits twice as long
        return true
    }

    /// Takes it off the bar. `fled` (it walks away: it left, was run from, or you lost) says goodbye with a bubble.
    func dismiss(fled: Bool, fade: Bool = false) {
        guard visitor != nil else { return }
        #if SELFTEST
        WWLog.write("wild", "dismiss fled=\(fled) presence=\(app.walker.presence) locked=\(app.locked) enabled=\(app.enabled) meeting=\(app.meeting) visible=\(app.walker.window.isVisible)")
        #endif
        token += 1
        visitor = nil
        if let ball = fight?.aiming { app.balls.grant(ball) }   // never thrown: you get it back
        fight = nil
        lastChance?.cancel(); lastChance = nil
        timer?.cancel(); timer = nil
        card?.orderOut(nil); card = nil
        let leaving = actor
        actor = nil
        app.walker.setFaceOff(nil)
        if fled {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { leaving?.remove() }
            else { departing?.remove(); departing = leaving; leaving?.flee { [weak self, weak leaving] in leaving?.remove(); if self?.departing === leaving { self?.departing = nil } } }
            app.walker.handle(.oneShot(Bubble.text("BYE"), duration: 1.5))
        } else {
            departing?.remove(); departing = nil
            if fade { departing = leaving; leaving?.leave() } else { leaving?.remove() }
        }
        changed()
    }

    // MARK: On screen

    /// Where it stands and where it comes from (screen x): a little way ahead of the buddy, on the side with more room, never inside the notch.
    private func places(on screen: NSScreen, width: CGFloat) -> (stand: CGFloat, from: CGFloat) {
        let w = app.walker!
        let sw = w.sprite.size.width
        let buddy = buddyX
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

    /// Screen x of the buddy's centre.
    var buddyX: CGFloat {
        let w = app.walker!
        return w.stageFrame.minX + (w.currentPosition()?.x ?? 0) + w.sprite.size.width / 2
    }

    private func show(_ s: WildSpecies, shiny: Bool) -> Bool {
        guard let screen = NSScreen.screens.first, let a = WildActor(pack: pack(s.name), shiny: shiny, screen: screen) else { return false }
        actor = a
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        a.prepare(maxSize: Double(spriteHeight)) { [weak self, weak a] in   // sizes first: nothing plays at a wrong size
            guard let self, let a, self.actor === a else { return }
            let p = self.places(on: screen, width: a.width)
            self.app.walker.setFaceOff(p.stand)
            a.enter(at: p.stand, from: p.from, buddy: (self.buddyX, self.app.walker.sprite.size.width), still: still) { [weak self, weak a] in
                guard let self, let a, self.actor === a, self.card == nil else { return }
                self.showCard(s, shiny: shiny, under: a.screenX, on: screen)
                if s.legendary || s.mythical {   // its arrival is an occasion
                    let gold = NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1)
                    a.effect(from: a.screenX, to: a.screenX, color: gold, seconds: 0.7)
                    a.pop("LEGENDARY!", atScreen: a.screenX, color: gold)
                    if Chirps.enabled { Chirps.shared.play(.sparkle) }
                }
                self.app.walker.handle(.oneShot(Bubble.exclaimArt, duration: 1.5))
            }
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "A wild \(s.name) appeared", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        return true
    }

    private func showCard(_ s: WildSpecies, shiny: Bool, under x: CGFloat, on screen: NSScreen) {
        let hp = Fighter(s, hpScale: Battle.wildHPScale).maxHP
        var state = BattleBoxState(wild: .init(name: s.name, hp: hp, maxHP: hp, shiny: shiny), types: s.types)
        state.legendary = s.legendary || s.mythical
        let view = BattleCardView(state: state)
        let c = BattlePanel(contentRect: NSRect(origin: .zero, size: view.frame.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        c.isOpaque = false; c.backgroundColor = .clear; c.hasShadow = false
        c.isReleasedWhenClosed = false
        c.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        c.level = .statusBar
        c.acceptsMouseMovedEvents = true
        c.hidesOnDeactivate = false
        c.appearance = Theme.light
        c.contentView = view
        card = c
        view.onAction = { [weak self] in self?.act($0) }
        view.onResize = { [weak self] in self?.placeCard(under: x, on: screen) }
        placeCard(under: x, on: screen)
        c.orderFrontRegardless()
        view.animateIn()
    }

    /// The box hangs just under the bar, its pointer under the wild one.
    private func placeCard(under x: CGFloat, on screen: NSScreen) {
        guard let c = card, let v = box else { return }
        let bar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        let size = v.frame.size
        let cx = min(max(x - size.width / 2, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        v.pointerX = x - cx
        c.setFrame(NSRect(x: cx, y: screen.frame.maxY - bar - size.height - 3, width: size.width, height: size.height), display: true)
        v.needsDisplay = true
    }

    #if SELFTEST
    /// The buddy and the visitor as they are on screen right now, 360 pt around the visitor, at 4x (presentation layers); the box beside it as `<path>.box.png`.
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
        if let v = box, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + ".box.png"))
        }
    }
    var testInfo: String {
        "presence=\(app.walker.presence) visitor=\(visitor?.name ?? "-") card=\(card?.isVisible ?? false) every=\(everyMinutes) today=\(countToday) \(fightInfo) \(actor?.testInfo ?? departing?.testInfo ?? "actor=-")"
    }
    #endif
}
