import AppKit

/// The battle as it plays on screen (stages E6 and E7): a turn is played strike by strike (the engine decides each as it comes), its events acted out one by one (animations,
/// the hit landing on the right picture, HP, words), each step a one-shot delay that dies with the visit.
struct Fight {
    var battle: Battle
    let buddyName: String
    var buddyAnims: [String?]      // per move of the buddy
    var wildAnims: [String?]       // per move of the wild one
    var buddyFiles: [String: String]   // the buddy's own animation files by name, for their timing
    var shownWildHP: Int
    var shownYouHP: Int
    var lastYou: String? = nil, lastWild: String? = nil
    var dodging = false                          // the dodge window is open
    var dodged = false
    var aiming: Ball? = nil                      // the ball being aimed with the catch ring
    var aimedAt = Date.distantPast
    var saidCatchNow = false
    var newSpecies = false
    var timings: [String: MoveAnimator.Timing] = [:]   // your moves' animations, read when the fight starts      // the type of each side's last move (the colour of its impact)
}

extension WildController {
    static func typeColor(_ t: String) -> NSColor { Pokedex.color(forType: t) }

    func act(_ action: BattleAction) {
        switch action {
        case .run: if fight?.battle.outcome == .fallen { letGo() } else { dismiss(fled: true) }
        case .fight: startFight()
        case .move(let i): if box?.state.busy == false { takeTurn(i) }
        case .dodge: if fight?.dodging == true, fight?.dodged == false { fight?.dodged = true; refreshDodge(true, message: "GET READY!") }
        case .throwNow: if let f = fight, Date().timeIntervalSince(f.aimedAt) > 0.35 { releaseBall() }   // not the second half of a double click
        case .ball(let b):
            guard fight != nil, box?.state.busy == false, app.balls.spend(b) else { return }
            aim(b)
        }
    }

    // MARK: Turns and the dodge window

    var dodgeOn: Bool { app.defaults.object(forKey: "wildDodge") == nil || app.defaults.bool(forKey: "wildDodge") }
    static let dodgeSeconds = 0.55, ringSeconds = 1.3, ringLoops = 4

    private func takeTurn(_ index: Int) {
        guard var f = fight else { return }
        let order = f.battle.startTurn(use: index)
        guard !order.isEmpty else { return }
        fight = f
        stayFor(Self.fightStay)
        refreshBox(busy: true)
        runSides(order[...])
    }

    /// Each side strikes in turn. When it is the wild one's go, you get the dodge window first: your own attack is never held up by it.
    private func runSides(_ sides: ArraySlice<Side>) {
        guard let f = fight, f.battle.outcome == .ongoing, let side = sides.first else { return finishTurn() }
        let rest = sides.dropFirst()
        if side == .wild, dodgeOn { openDodge { [weak self] dodged in self?.doStrike(.wild, dodged: dodged, then: rest) } }
        else { doStrike(side, dodged: false, then: rest) }
    }

    private func doStrike(_ side: Side, dodged: Bool, then rest: ArraySlice<Side>) {
        guard var f = fight else { return }
        let events = f.battle.strike(side, dodged: dodged)
        fight = f
        if dodged {
            app.walker.battleDodge(aside: (actor?.screenX ?? 0) > buddyX ? -12 : 12)
            actor?.pop("DODGE!", atScreen: buddyX, color: .white)
        }
        play(events[...], token: token) { [weak self] in self?.runSides(rest) }
    }

    private func openDodge(_ then: @escaping (Bool) -> Void) {
        guard var f = fight, let theirs = f.battle.planWild() else { return then(false) }
        f.dodging = true; f.dodged = false
        fight = f
        actor?.telegraph(f.wildAnims.indices.contains(theirs) ? f.wildAnims[theirs] : nil)
        refreshDodge(true, message: "\(visitor?.name ?? "IT") ATTACKS!")
        later(Self.dodgeSeconds, token) { [weak self] in
            guard let self, let g = self.fight, g.dodging else { return }
            self.fight?.dodging = false
            self.refreshDodge(false, message: nil)
            then(g.dodged)
        }
    }

    private func refreshDodge(_ on: Bool, message: String?) {
        guard let v = box else { return }
        var st = v.state
        st.dodge = on; st.busy = true
        if let message { st.message = message }
        v.state = st
    }

    // MARK: Catch ring

    /// The ball is in your hand: a ring closes on the wild one again and again; click (or Space) while it is small. It only throws by itself after the
    /// last closing. A Master Ball (and Reduce Motion) just flies.
    private func aim(_ ball: Ball) {
        guard fight != nil else { return }
        lastChance?.cancel(); lastChance = nil; box?.setDrain(nil)
        guard ball != .master, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let a = actor else { return throwNow(ball, timing: 1) }
        fight?.aiming = ball
        fight?.aimedAt = Date()
        if var st = box?.state { st.aiming = true; st.busy = true; st.message = "CLICK WHEN SMALL!"; box?.state = st }
        a.catchRing(seconds: Self.ringSeconds, loops: Self.ringLoops)
        stayFor(Self.fightStay)
        let t = token, started = fight?.aimedAt
        Scheduler.after(Self.ringSeconds * Double(Self.ringLoops), owner: "Wild.ring") { [weak self] in
            if let self, self.token == t, self.fight?.aimedAt == started, self.fight?.aiming != nil { self.releaseBall() }
        }
    }

    private func releaseBall() {
        guard let ball = fight?.aiming, let a = actor else { return }
        let size = a.ringScale
        a.stopRing()
        fight?.aiming = nil
        if var st = box?.state { st.aiming = false; box?.state = st }
        let (timing, word): (Double, String?) = size <= 0.35 ? (1.5, "EXCELLENT!") : size <= 0.55 ? (1.3, "GREAT!") : size <= 0.75 ? (1.15, "NICE!") : (1, nil)
        if let word { a.pop(word, atScreen: a.screenX, color: timing > 1.4 ? NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1) : .white) }
        throwNow(ball, timing: timing)
    }

    private func throwNow(_ ball: Ball, timing: Double) {
        endLastChance()
        fight?.newSpecies = visitor.map { app.dex.caught[$0.id] == nil } ?? false
        guard var f = fight else { return }
        let events = f.battle.throwBall(ball, timing: timing, counter: false)   // if it breaks out, the wild one strikes as its own step (dodgeable)
        guard !events.isEmpty else { return }
        fight = f
        stayFor(Self.fightStay)
        refreshBox(busy: true)
        play(events[...], token: token) { [weak self] in self?.runSides([.wild]) }
    }

    /// Out cold: eight seconds to throw one ball, else it fades.
    private func openLastChance() {
        lastChance?.cancel()
        lastChance = Scheduler.timer(Self.chanceSeconds, owner: "Wild.lastChance") { [weak self] in self?.letGo() }
        refreshBox(message: "IT FELL! CATCH IT?", busy: false)
        box?.setDrain(Self.chanceSeconds)
    }

    func endLastChance() { lastChance?.cancel(); lastChance = nil; box?.setDrain(nil) }

    private func letGo() {
        guard var f = fight, f.battle.outcome == .fallen else { return }
        endLastChance()
        f.battle.letGo(); fight = f
        refreshBox(message: "YOU LET IT GO.", busy: true)
        actor?.faint {}
        later(1.4, token) { [weak self] in self?.dismiss(fled: false, fade: true) }
    }

    private func startFight() {
        guard fight == nil, let s = visitor, let path = app.spritePath else { return }
        let all = EncounterData.species(in: Pokedex.folderURL())
        defer { EncounterData.reset() }
        let mine = app.speciesID(path).flatMap { id in all.first { $0.id == id } }
        let name = spriteDisplayName(path)
        let you = mine.map { Fighter($0) } ?? Fighter.generic(name: name)
        let battle = Battle(you: you, wild: s, seed: UInt64.random(in: 0...UInt64.max))
        // The buddy's own animation files, by name.
        let dir = (path as NSString).deletingLastPathComponent + "/anims"
        var files: [String: String] = [:]
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".gif") { files[String(f.dropLast(4))] = dir + "/" + f }
        let have = app.walker.extraNames.filter { files[$0] != nil }
        var mineAnims = MoveAnimator.assign(battle.you.moves, types: battle.you.types, available: have)
        let chosen = app.eventChoices(for: path)   // the studio's BATTLE page overrides the automatic pick
        for i in mineAnims.indices { if let k = chosen["move\(i + 1)"], k.hasPrefix("x:"), files[String(k.dropFirst(2))] != nil { mineAnims[i] = String(k.dropFirst(2)) } }
        fight = Fight(battle: battle, buddyName: name,
                      buddyAnims: mineAnims,
                      wildAnims: MoveAnimator.assign(battle.wild.moves, types: battle.wild.types, available: actor?.animationNames ?? []),
                      buddyFiles: files, shownWildHP: battle.wild.hp, shownYouHP: battle.you.hp)
        stayFor(Self.fightStay)
        // Read and decode your move animations now, not in the middle of a hit.
        for name in Set(mineAnims.compactMap { $0 }) {
            _ = app.walker.extraLoader?(name)
            if let f = files[name] { fight?.timings[name] = MoveAnimator.timing(file: f) }
        }
        actor?.preload(fight?.wildAnims.compactMap { $0 } ?? [])
        _ = app.walker.packLoader?(.sad); _ = app.walker.packLoader?(.pain)
        // The opening sweep, then the choices.
        let legendary = s.legendary || s.mythical
        let seconds = actor.map { $0.sweep(at: ($0.screenX + buddyX) / 2, gold: legendary) } ?? 0
        refreshBox(message: seconds > 0 ? "BATTLE!" : "WHAT WILL YOU DO?", busy: seconds > 0)
        if seconds > 0 { later(seconds, token) { [weak self] in self?.refreshBox(message: "WHAT WILL YOU DO?", busy: false) } }
    }

    /// The box, from the fight as it is shown right now.
    func refreshBox(message: String? = nil, busy: Bool? = nil) {
        guard let v = box, let f = fight, let s = visitor else { return }
        let have = app.balls.counts()
        var st = v.state
        st.wild = .init(name: s.name, hp: f.shownWildHP, maxHP: f.battle.wild.maxHP, shiny: shiny)
        st.you = .init(name: f.buddyName, hp: f.shownYouHP, maxHP: f.battle.you.maxHP)
        let signatures = f.buddyAnims.map { $0.map { AnimFamily.of($0) == .signature } ?? false }
        st.moves = f.battle.you.moves.enumerated().map { i, m in .init(name: m.name, type: m.type, signature: signatures.indices.contains(i) && signatures[i],
                                                                     preview: f.buddyAnims.indices.contains(i) ? f.buddyAnims[i].flatMap { f.buddyFiles[$0] } : nil) }
        st.balls = Ball.allCases.map { ($0, have[$0] ?? 0) }
        st.fallen = f.battle.outcome == .fallen
        st.odds = Dictionary(uniqueKeysWithValues: Ball.allCases.map { ($0, Int((f.battle.catchOdds($0) * 100).rounded())) })
        st.best = Dictionary(uniqueKeysWithValues: Ball.allCases.map { ($0, Int((f.battle.catchOdds($0, timing: 1.5) * 100).rounded())) })
        if let message { st.message = message }
        if let busy { st.busy = busy }
        v.state = st
    }

    private func later(_ seconds: Double, _ token: Int, _ work: @escaping () -> Void) {
        Scheduler.after(seconds, owner: "Wild.turn") { [weak self] in if let self, self.token == token, self.visitor != nil { work() } }
    }

    private func play(_ events: ArraySlice<BattleEvent>, token: Int, then: @escaping () -> Void) {
        guard let e = events.first else { return then() }
        let rest = events.dropFirst()
        #if SELFTEST
        let began = CACurrentMediaTime()
        #endif
        let wait = perform(e, token: token)
        #if SELFTEST
        WWLog.write("wild", "step ms=\(String(format: "%.2f", (CACurrentMediaTime() - began) * 1000)) \(String(describing: e).prefix(24))")
        #endif
        later(wait, token) { [weak self] in self?.play(rest, token: token, then: then) }
    }

    /// Acts out one event; returns how long it takes.
    private func perform(_ event: BattleEvent, token: Int) -> Double {
        guard var f = fight, let a = actor, let s = visitor else { return 0 }
        defer { if fight != nil { fight = f } }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let meX = buddyX, themX = a.screenX
        func name(_ side: Side) -> String { side == .you ? f.buddyName : s.name }
        func x(_ side: Side) -> CGFloat { side == .you ? meX : themX }
        switch event {
        case let .used(side, move):
            refreshBox(message: "\(name(side)): \(move.name)!")
            if side == .you { f.lastYou = move.type } else { f.lastWild = move.type }
            fight = f
            if Chirps.enabled { Chirps.shared.play(["fire", "electric", "dragon"].contains(move.type) ? .attention : ["fairy", "psychic", "ghost"].contains(move.type) ? .sparkle : .tick) }
            let melee = move.intent == .melee || move.intent == .heavy || move.intent == .slash
            let distance = max(0, abs(themX - meX) - 46), towards: CGFloat = themX > meX ? 1 : -1
            let list = side == .you ? f.battle.you.moves : f.battle.wild.moves
            let anims = side == .you ? f.buddyAnims : f.wildAnims
            let anim = list.firstIndex(of: move).flatMap { anims.indices.contains($0) ? anims[$0] : nil }
            let t: MoveAnimator.Timing
            if side == .you {
                t = anim.flatMap { f.timings[$0] } ?? MoveAnimator.Timing()
                app.walker.battleAct([anim, "Attack", "Strike", "Hop"].compactMap { $0 }, lunge: melee && !still ? distance * towards : 0, timing: t)
                if melee, !still, let w = app.walker, let image = w.sprite.frames.first {
                    a.trail(image, size: w.sprite.size, bottom: w.stageFrame.minY, mirrored: w.spriteLayer.transform.m11 < 0, from: meX, to: meX + distance * towards, start: t.rush, seconds: max(0.15, t.hit - t.rush))
                }
            } else {
                t = anim.map { a.timing($0) } ?? MoveAnimator.Timing()
                if !still { a.attack(anim, lunge: melee ? distance : 0, timing: t) }
            }
            let hit = min(max(t.hit, 0.3), 1.3)
            if !melee {
                let from = x(side), to = x(side == .you ? .wild : .you), color = Self.typeColor(move.type), start = min(t.rush, hit * 0.5)
                later(start, token) { [weak a] in a?.effect(from: from, to: to, color: color, seconds: max(0.2, hit - start)) }
            }
            return hit
        case let .missed(side):
            a.pop("MISS", atScreen: x(side == .you ? .wild : .you), color: .white)
            refreshBox(message: "IT MISSED!")
            return 0.8
        case let .damage(side, amount, critical, effect):
            if side == .wild { f.shownWildHP = max(0, f.shownWildHP - amount) } else { f.shownYouHP = max(0, f.shownYouHP - amount) }
            fight = f
            let max_ = side == .wild ? f.battle.wild.maxHP : f.battle.you.maxHP, left = side == .wild ? f.shownWildHP : f.shownYouHP
            let low = left * 4 < max_
            let finishing = side == .wild && left == 0, heavy = critical || effect > 1
            var extra = 0.0
            if amount > 0 {
                let color = Self.typeColor(lastType(side))
                if side == .wild { a.setLow(low && left > 0); a.hit(low: low, slow: finishing ? 2.5 : 1) }
                else { app.walker.battleAct(low ? ["@pain", "@sad"] : ["@sad"]) }
                a.effect(from: x(side), to: x(side), color: color, seconds: finishing ? 1.1 : 0.45)
                a.shock(at: x(side), color: color, rings: effect > 1 ? 2 : 1, gold: critical, slow: finishing ? 2.5 : 1)
                if finishing { a.shock(at: x(side), color: color, rings: 0, gold: false, dim: true); extra = 0.7 }
                // The hit stop: both hold for a beat, then the one that was hit shakes. None for a weak hit.
                if !still, effect >= 1 {
                    let hold = heavy ? 0.14 : 0.07
                    if heavy { if side == .wild { app.walker.battleSwell() } else { a.swell() } }
                    app.walker.battleFreeze(); a.freeze()
                    let walker = app.walker!
                    Scheduler.after(hold, owner: "Wild.hitstop") { [weak a] in   // (not tied to the visit: a thaw must never be lost)
                        walker.battleThaw(); a?.thaw()
                        if side == .wild { a?.shake() } else { walker.battleShake() }
                    }
                    extra += hold
                }
                if Chirps.enabled { Chirps.shared.play(.tick) }
            }
            // The moment to switch from attacking to throwing.
            if side == .wild, left > 0, !f.saidCatchNow, let best = [Ball.poke, .great, .ultra].last(where: { (app.balls.counts()[$0] ?? 0) > 0 }), f.battle.catchOdds(best) >= 0.5 {
                f.saidCatchNow = true; fight = f
                later(0.5, token) { [weak self] in guard let self, let a = self.actor else { return }; a.pop("CATCH NOW?", atScreen: a.screenX, color: NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1)) }
            }
            a.pop("-\(amount)", atScreen: x(side), color: critical ? NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1) : .white)
            refreshBox(message: effect == 0 ? "IT HAD NO EFFECT..." : critical ? "A CRITICAL HIT!" : effect > 1 ? "IT'S SUPER EFFECTIVE!" : effect < 1 ? "NOT VERY EFFECTIVE..." : nil)
            return 1.0 + extra
        case .hungOn:
            refreshBox(message: "\(s.name) HUNG ON!")
            return 1.0
        case .fallen:
            a.collapse()
            refreshBox(message: "\(s.name) FELL!")
            return 0.9
        case let .fainted(side):
            if side == .wild { a.faint {}; refreshBox(message: "\(s.name) FAINTED!") }
            else { app.walker.battleAct(["@pain", "@sad"]); refreshBox(message: "YOU ARE WORN OUT!") }
            return 1.6
        case let .threw(ball, shakes, caught):
            refreshBox(message: "YOU THREW A BALL!")
            let kind: BallLogo.Kind = ball == .poke ? .poke : ball == .master ? .master : .great
            let seconds = WildActor.ballSeconds(shakes: shakes)
            if still { later(seconds, token) { [weak self] in self?.refreshBox(message: caught ? "GOTCHA!" : "IT BROKE FREE!") } }
            else {
                let new = f.newSpecies, isShiny = shiny
                a.throwBall(kind, from: meX, shakes: shakes, caught: caught) { [weak self, weak a] in
                    guard let self, self.token == token else { return }
                    self.refreshBox(message: caught ? "GOTCHA! CAUGHT!" : "IT BROKE FREE!")
                    guard caught, let a else { return }
                    a.goldFlash(shiny: isShiny)
                    if new { a.pop("NEW!", atScreen: a.screenX, color: NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1)) }
                    if isShiny, Chirps.enabled { Chirps.shared.play(.sparkle) }
                }
            }
            return seconds + 0.9
        }
    }

    /// The type of the move that just hit `side`: the last one the other side used.
    private func lastType(_ side: Side) -> String {
        guard let f = fight else { return "normal" }
        return (side == .wild ? f.lastYou : f.lastWild) ?? "normal"
    }

    private func finishTurn() {
        guard let f = fight, let s = visitor else { return }
        switch f.battle.outcome {
        case .ongoing: refreshBox(message: "WHAT WILL YOU DO?", busy: false)
        case .caught:
            app.recordCatch(s.id, shiny: shiny)
            if shiny { var seen = app.shinyDex; seen[String(s.id)] = true; app.defaults.set(seen, forKey: "shinySeen") }
            app.walker.handle(.mood(.cheer, seconds: 2))
            app.haptic(.done)
            if Chirps.enabled { Chirps.shared.play(.done) }
            later(0.5, token) { [weak self] in   // the caught ball goes home to the pokéball in the menu bar
                guard let self else { return }
                if let icon = self.app.ballPoint() { self.actor?.stow(to: icon) }
            }
            later(1.8, token) { [weak self] in self?.dismiss(fled: false, fade: true) }
        case .fallen: openLastChance()
        case .wildFainted:   // the last throw failed: it wakes and runs
            refreshBox(message: "IT WOKE UP AND FLED!")
            later(0.9, token) { [weak self] in self?.dismiss(fled: true) }
        case .youFainted:
            later(0.4, token) { [weak self] in self?.dismiss(fled: true); self?.holdOff(); self?.changed() }
        }
    }

    #if SELFTEST
    var fightInfo: String {
        guard let f = fight else { return "fight=- balls=\(app.balls.counts().map { "\($0.key.rawValue):\($0.value)" }.sorted().joined(separator: ","))" }
        return "fight=\(f.battle.outcome) turn=\(f.battle.turns) you=\(f.battle.you.hp)/\(f.battle.you.maxHP) wild=\(f.battle.wild.hp)/\(f.battle.wild.maxHP) busy=\(box?.state.busy ?? false) msg=\(box?.state.message ?? "") anims=\(f.buddyAnims.map { $0 ?? "-" }.joined(separator: ",")) wildAnims=\(f.wildAnims.map { $0 ?? "-" }.joined(separator: ",")) balls=\(app.balls.counts().map { "\($0.key.rawValue):\($0.value)" }.sorted().joined(separator: ",")) caughtTotal=\(app.dex.caught.count)"
    }
    #endif
}
