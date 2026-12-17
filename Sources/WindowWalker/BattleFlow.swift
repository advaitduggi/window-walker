import AppKit

/// The battle as it plays on screen (stages E6 and E7): the engine decides a turn at once, then its events are acted out one by one (animations,
/// the hit landing on the right picture, HP, words), each step a one-shot delay that dies with the visit.
struct Fight {
    var battle: Battle
    let buddyName: String
    var buddyAnims: [String?]      // per move of the buddy
    var wildAnims: [String?]       // per move of the wild one
    var buddyFiles: [String: String]   // the buddy's own animation files by name, for their timing
    var shownWildHP: Int
    var shownYouHP: Int
    var lastYou: String? = nil, lastWild: String? = nil   // the type of each side's last move (the colour of its impact)
}

extension WildController {
    static func typeColor(_ t: String) -> NSColor { Pokedex.color(forType: t) }

    func act(_ action: BattleAction) {
        switch action {
        case .run: if fight?.battle.outcome == .fallen { letGo() } else { dismiss(fled: true) }
        case .fight: startFight()
        case .move(let i): if box?.state.busy == false { turn { $0.turn(use: i) } }
        case .ball(let b):
            guard fight != nil, box?.state.busy == false, app.balls.spend(b) else { return }
            throwNow(b, timing: 1)
        }
    }

    private func throwNow(_ ball: Ball, timing: Double) {
        endLastChance()
        turn { $0.throwBall(ball, timing: timing) }
    }

    /// Out cold: eight seconds to throw one ball, else it fades.
    private func openLastChance() {
        lastChance?.cancel()
        lastChance = Scheduler.timer(Self.chanceSeconds, owner: "Wild.lastChance") { [weak self] in self?.letGo() }
        refreshBox(message: "IT FELL!", busy: false)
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
        refreshBox(message: "WHAT WILL YOU DO?", busy: false)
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
        if let message { st.message = message }
        if let busy { st.busy = busy }
        v.state = st
    }

    /// Runs one turn of the engine and acts it out.
    private func turn(_ run: (inout Battle) -> [BattleEvent]) {
        guard var f = fight else { return }
        let events = run(&f.battle)
        guard !events.isEmpty else { return }
        fight = f
        stayFor(Self.fightStay)
        refreshBox(busy: true)
        play(events[...], token: token)
    }

    private func later(_ seconds: Double, _ token: Int, _ work: @escaping () -> Void) {
        Scheduler.after(seconds, owner: "Wild.turn") { [weak self] in if let self, self.token == token, self.visitor != nil { work() } }
    }

    private func play(_ events: ArraySlice<BattleEvent>, token: Int) {
        guard let e = events.first else { return finishTurn() }
        let rest = events.dropFirst()
        later(perform(e, token: token), token) { [weak self] in self?.play(rest, token: token) }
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
            let melee = move.intent == .melee || move.intent == .heavy || move.intent == .slash
            let distance = max(0, abs(themX - meX) - 46), towards: CGFloat = themX > meX ? 1 : -1
            let list = side == .you ? f.battle.you.moves : f.battle.wild.moves
            let anims = side == .you ? f.buddyAnims : f.wildAnims
            let anim = list.firstIndex(of: move).flatMap { anims.indices.contains($0) ? anims[$0] : nil }
            let t: MoveAnimator.Timing
            if side == .you {
                t = anim.flatMap { f.buddyFiles[$0] }.map { MoveAnimator.timing(file: $0) } ?? MoveAnimator.Timing()
                app.walker.battleAct([anim, "Attack", "Strike", "Hop"].compactMap { $0 }, lunge: melee && !still ? distance * towards : 0, timing: t)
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
            if amount > 0 {
                if side == .wild { if !still { a.hit(low: low) } }
                else { app.walker.battleAct(low ? ["@pain", "@sad"] : ["@sad"]) }
                let type = lastType(side)
                a.effect(from: x(side), to: x(side), color: Self.typeColor(type), seconds: 0.45)
                if Chirps.enabled { Chirps.shared.play(.tick) }
            }
            a.pop("-\(amount)", atScreen: x(side), color: critical ? NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1) : .white)
            refreshBox(message: effect == 0 ? "IT HAD NO EFFECT..." : critical ? "A CRITICAL HIT!" : effect > 1 ? "IT'S SUPER EFFECTIVE!" : effect < 1 ? "NOT VERY EFFECTIVE..." : nil)
            return 1.0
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
            else { a.throwBall(kind, from: meX, shakes: shakes, caught: caught) { [weak self] in if let self, self.token == token { self.refreshBox(message: caught ? "GOTCHA! CAUGHT!" : "IT BROKE FREE!") } } }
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
