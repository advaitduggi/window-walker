import Foundation

// Wild encounters, stage E5: the turn-based battle, with no UI. Both sides are level 50, moves are damaging only, and every number comes from a
// seeded generator, so a fight can be replayed exactly. Kept to Foundation (with Encounter.swift it builds on its own for simulations).

/// The type chart: what an attacking type does to a defending one (1 when not listed).
enum TypeChart {
    private static let chart: [String: (strong: [String], weak: [String], none: [String])] = [
        "normal": ([], ["rock", "steel"], ["ghost"]),
        "fire": (["grass", "ice", "bug", "steel"], ["fire", "water", "rock", "dragon"], []),
        "water": (["fire", "ground", "rock"], ["water", "grass", "dragon"], []),
        "electric": (["water", "flying"], ["electric", "grass", "dragon"], ["ground"]),
        "grass": (["water", "ground", "rock"], ["fire", "grass", "poison", "flying", "bug", "dragon", "steel"], []),
        "ice": (["grass", "ground", "flying", "dragon"], ["fire", "water", "ice", "steel"], []),
        "fighting": (["normal", "ice", "rock", "dark", "steel"], ["poison", "flying", "psychic", "bug", "fairy"], ["ghost"]),
        "poison": (["grass", "fairy"], ["poison", "ground", "rock", "ghost"], ["steel"]),
        "ground": (["fire", "electric", "poison", "rock", "steel"], ["grass", "bug"], ["flying"]),
        "flying": (["grass", "fighting", "bug"], ["electric", "rock", "steel"], []),
        "psychic": (["fighting", "poison"], ["psychic", "steel"], ["dark"]),
        "bug": (["grass", "psychic", "dark"], ["fire", "fighting", "poison", "flying", "ghost", "steel", "fairy"], []),
        "rock": (["fire", "ice", "flying", "bug"], ["fighting", "ground", "steel"], []),
        "ghost": (["psychic", "ghost"], ["dark"], ["normal"]),
        "dragon": (["dragon"], ["steel"], ["fairy"]),
        "dark": (["psychic", "ghost"], ["fighting", "dark", "fairy"], []),
        "steel": (["ice", "rock", "fairy"], ["fire", "water", "electric", "steel"], []),
        "fairy": (["fighting", "dragon", "dark"], ["fire", "poison", "steel"], []),
    ]

    static func effect(_ attack: String, on defender: [String]) -> Double {
        guard let row = chart[attack] else { return 1 }
        return defender.reduce(1) { $0 * (row.none.contains($1) ? 0 : row.strong.contains($1) ? 2 : row.weak.contains($1) ? 0.5 : 1) }
    }
}

struct Fighter: Equatable {
    let name: String
    let types: [String]
    let maxHP: Int
    var hp: Int
    let attack: Int, defence: Int, spAttack: Int, spDefence: Int, speed: Int
    let moves: [WildMove]     // at most four
    let captureRate: Int

    static let level = 50

    init(name: String, types: [String], base: [Int], moves: [WildMove], captureRate: Int, hpScale: Double = 1) {
        let L = Self.level
        func stat(_ b: Int) -> Int { (2 * b * L) / 100 + 5 }
        self.name = name; self.types = types; self.captureRate = captureRate
        maxHP = max(1, Int((Double((2 * base[0] * L) / 100 + L + 10) * hpScale).rounded()))
        hp = maxHP
        attack = stat(base[1]); defence = stat(base[2]); spAttack = stat(base[3]); spDefence = stat(base[4]); speed = stat(base[5])
        self.moves = Array(moves.prefix(4))
    }

    init(_ s: WildSpecies, hpScale: Double = 1) {
        self.init(name: s.name, types: s.types, base: s.stats, moves: s.moves, captureRate: s.captureRate, hpScale: hpScale)
    }

    /// A buddy that is not a Pokémon (your own GIF): an average Normal type that can still fight.
    static func generic(name: String) -> Fighter {
        func m(_ n: String, _ power: Int, _ acc: Int, _ priority: Int) -> WildMove {
            WildMove(name: n, type: "normal", power: power, accuracy: acc, physical: true, priority: priority, intent: .melee)
        }
        return Fighter(name: name, types: ["normal"], base: [80, 80, 80, 80, 80, 80],
                       moves: [m("Body Slam", 85, 100, 0), m("Slam", 80, 75, 0), m("Headbutt", 70, 100, 0), m("Quick Attack", 40, 100, 1)], captureRate: 45)
    }
}

enum Side: Equatable { case you, wild }
enum Ball: String, CaseIterable { case poke, great, ultra, master
    var bonus: Double { self == .great ? 1.5 : self == .ultra ? 2 : 1 }
}

enum BattleEvent: Equatable {
    case used(Side, WildMove)
    case missed(Side)
    case damage(Side, amount: Int, critical: Bool, effect: Double)   // the side that was hit
    case hungOn                                                       // the wild one holds on at 1 HP, once
    case fallen                                                       // the wild one is out cold: one last throw
    case fainted(Side)
    case threw(Ball, shakes: Int, caught: Bool)
}

enum BattleOutcome: Equatable { case ongoing, fallen, caught, wildFainted, youFainted }

struct Battle {
    // Tuned by simulation so a fight lasts a few turns and you seldom lose (see CLAUDE.md for the numbers).
    static var wildHPScale = 0.8       // the wild one's HP
    static var damageScale = 0.4       // every hit, both sides
    static var wildDamageScale = 0.5   // the wild one's hits on you, on top
    static let criticalChance = 1.0 / 16
    static let fallenPenalty = 0.6     // a ball has to work for an out-cold Pokémon

    private(set) var you: Fighter
    private(set) var wild: Fighter
    private(set) var outcome = BattleOutcome.ongoing
    private(set) var turns = 0
    private var hungOnUsed = false
    private var rng: SeededRNG
    private var planned: Int?          // the wild one's move, chosen early so it can be shown
    static let dodgeCut = 0.6          // what a dodged hit still does
    private var dodging = false

    init(you: Fighter, wild: WildSpecies, seed: UInt64) {
        self.you = you
        self.wild = Fighter(wild, hpScale: Self.wildHPScale)
        rng = SeededRNG(seed: seed)
    }

    private func fighter(_ s: Side) -> Fighter { s == .you ? you : wild }

    /// Damage before the random roll and criticals.
    static func base(_ move: WildMove, from a: Fighter, to d: Fighter) -> Double {
        let atk = Double(move.physical ? a.attack : a.spAttack), def = Double(max(move.physical ? d.defence : d.spDefence, 1))
        let stab = a.types.contains(move.type) ? 1.5 : 1
        return ((2 * Double(Fighter.level) / 5 + 2) * Double(move.power) * atk / def / 50 + 2) * stab * TypeChart.effect(move.type, on: d.types)
    }

    static func expected(_ move: WildMove, from a: Fighter, to d: Fighter) -> Double { base(move, from: a, to: d) * Double(move.accuracy) / 100 }

    static func best(_ a: Fighter, against d: Fighter) -> Int {
        a.moves.indices.max { expected(a.moves[$0], from: a, to: d) < expected(a.moves[$1], from: a, to: d) } ?? 0
    }

    /// The wild one's choice: its strongest move 7 times in 10, any of them otherwise.
    private mutating func wildChoice() -> Int {
        guard !wild.moves.isEmpty else { return 0 }
        return Double.random(in: 0..<1, using: &rng) < 0.7 ? Self.best(wild, against: you) : Int.random(in: wild.moves.indices, using: &rng)
    }

    private mutating func strike(_ side: Side, _ index: Int, into events: inout [BattleEvent]) {
        let a = fighter(side), d = fighter(side == .you ? .wild : .you)
        guard outcome == .ongoing, a.hp > 0, a.moves.indices.contains(index) else { return }
        let move = a.moves[index], target: Side = side == .you ? .wild : .you
        events.append(.used(side, move))
        guard Int.random(in: 0..<100, using: &rng) < move.accuracy else { events.append(.missed(side)); return }
        let effect = TypeChart.effect(move.type, on: d.types)
        let critical = effect > 0 && Double.random(in: 0..<1, using: &rng) < Self.criticalChance
        let scale = Self.damageScale * (side == .wild ? Self.wildDamageScale : 1)
        var amount = effect > 0 ? max(1, Int(Self.base(move, from: a, to: d) * scale * (critical ? 1.5 : 1) * Double.random(in: 0.85...1, using: &rng))) : 0
        if side == .wild, dodging, amount > 0 { amount = max(1, Int(Double(amount) * Self.dodgeCut)) }
        amount = min(amount, d.hp)
        var held = false
        if target == .wild, amount == wild.hp, !hungOnUsed { amount = wild.hp - 1; hungOnUsed = true; held = true }   // a catch is always possible once
        if target == .wild { wild.hp -= amount } else { you.hp -= amount }
        events.append(.damage(target, amount: amount, critical: critical, effect: effect))
        if held { events.append(.hungOn) }
        if fighter(target).hp <= 0 {
            if target == .wild { events.append(.fallen); outcome = .fallen }
            else { events.append(.fainted(target)); outcome = .youFainted }
        }
    }

    #if SELFTEST
    mutating func testWeaken() { wild.hp = 1; hungOnUsed = true }
    #endif

    private var mineIndex = 0          // your move this turn

    /// The wild one's move for its next strike, chosen now so it can be shown.
    mutating func planWild() -> Int? {
        guard outcome == .ongoing, !wild.moves.isEmpty else { return nil }
        if planned == nil { planned = wildChoice() }
        return planned
    }

    /// A turn in steps: picks both moves and says who goes first (priority, then speed; a tie is a coin flip). Each side then `strike`s in that order,
    /// so the wild one's hit can be dodged at the moment it comes.
    mutating func startTurn(use index: Int) -> [Side] {
        guard outcome == .ongoing, you.moves.indices.contains(index) else { return [] }
        turns += 1
        mineIndex = index
        let theirs = planned ?? wildChoice()
        planned = theirs
        let mine = you.moves[index].priority, other = wild.moves.indices.contains(theirs) ? wild.moves[theirs].priority : 0
        let youFirst = mine != other ? mine > other : you.speed != wild.speed ? you.speed > wild.speed : Bool.random(using: &rng)
        return youFirst ? [.you, .wild] : [.wild, .you]
    }

    /// One side's strike. `dodged`: you got out of most of the wild one's hit.
    mutating func strike(_ side: Side, dodged: Bool = false) -> [BattleEvent] {
        var events: [BattleEvent] = []
        if side == .you { strike(.you, mineIndex, into: &events) }
        else {
            dodging = dodged
            strike(.wild, planned ?? wildChoice(), into: &events)
            dodging = false; planned = nil
        }
        return events
    }

    /// One whole turn at once (the simulations).
    mutating func turn(use index: Int, dodged: Bool = false) -> [BattleEvent] {
        startTurn(use: index).flatMap { strike($0, dodged: $0 == .wild && dodged) }
    }

    /// The chance in 65536 that one of the four shake checks passes (the games' formula); 65536 = certain.
    static func shakeChance(maxHP: Int, hp: Int, rate: Int, ball: Ball, timing: Double = 1) -> Int {
        guard ball != .master else { return 65536 }
        let a = Double(3 * maxHP - 2 * hp) * Double(rate) * ball.bonus * timing / Double(3 * maxHP)
        guard a < 255 else { return 65536 }
        return Int(65536 / pow(255 / max(a, 0.01), 0.25))
    }

    static func catchChance(maxHP: Int, hp: Int, rate: Int, ball: Ball, timing: Double = 1) -> Double {
        pow(Double(shakeChance(maxHP: maxHP, hp: hp, rate: rate, ball: ball, timing: timing)) / 65536, 4)
    }

    /// Throwing a ball is your turn: up to four shake checks, and if it breaks out the wild one attacks.
    /// The chance this throw catches. `timing` is the catch ring's bonus (1 = none). Out cold: the best a living one can have (1 HP), times 0.6.
    func catchOdds(_ ball: Ball, timing: Double = 1) -> Double {
        if ball == .master { return 1 }
        let fallen = outcome == .fallen
        let p = Self.catchChance(maxHP: wild.maxHP, hp: fallen ? 1 : wild.hp, rate: wild.captureRate, ball: ball, timing: timing)
        return fallen ? p * Self.fallenPenalty : p
    }

    /// Letting a fallen one go.
    mutating func letGo() { if outcome == .fallen { outcome = .wildFainted } }

    mutating func throwBall(_ ball: Ball, timing: Double = 1, counter: Bool = true) -> [BattleEvent] {
        if outcome == .fallen {   // one throw, nothing hits back: caught, or it wakes and is gone
            turns += 1
            let caught = Double.random(in: 0..<1, using: &rng) < catchOdds(ball, timing: timing)
            outcome = caught ? .caught : .wildFainted
            return [.threw(ball, shakes: caught ? 3 : Int.random(in: 0...3, using: &rng), caught: caught)]
        }
        guard outcome == .ongoing else { return [] }
        turns += 1
        let b = Self.shakeChance(maxHP: wild.maxHP, hp: wild.hp, rate: wild.captureRate, ball: ball, timing: timing)
        var shakes = 0
        while shakes < 4, Int.random(in: 0..<65536, using: &rng) < b { shakes += 1 }
        let caught = shakes == 4
        var events: [BattleEvent] = [.threw(ball, shakes: min(shakes, 3), caught: caught)]
        if caught { outcome = .caught } else if counter { events += strike(.wild) }
        return events
    }
}
