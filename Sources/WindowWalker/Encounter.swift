import Foundation

// Wild encounters, stage E1: the data, how rare each species is, and which move goes with which kind of animation. No UI yet.
// Kept to Foundation so it can be checked on its own (`swiftc Encounter.swift main.swift`).

/// What kind of animation a move wants (written by `Scripts/encounter-data.swift`).
enum MoveIntent: String { case melee, heavy, slash, ranged, beam, burst, sound }

struct WildMove: Equatable {
    let name: String, type: String
    let power: Int, accuracy: Int
    let physical: Bool
    let priority: Int
    let intent: MoveIntent
}

struct WildSpecies: Equatable {
    let id: Int
    let name: String
    let types: [String]
    let stats: [Int]          // hp, attack, defence, sp. attack, sp. defence, speed
    let captureRate: Int
    let legendary: Bool, mythical: Bool, baby: Bool
    let stage: Int            // 0 basic or single, 1 middle, 2 final evolution
    let moves: [WildMove]     // the first four are the ones it fights with
}

/// `encounters.json` in the Pokémon sprites folder (`Scripts/fetch-pokemon.sh`). Read when an encounter needs it and dropped after; without the
/// file there are no encounters.
enum EncounterData {
    private static var cache: (path: String, species: [WildSpecies])?

    static func species(in folder: URL) -> [WildSpecies] {
        let path = folder.appendingPathComponent("encounters.json").path
        if let cache, cache.path == path { return cache.species }
        let data = FileManager.default.contents(atPath: path)
        let list = data.map { $0.count < 4_000_000 ? parse($0) : [] } ?? []
        cache = (path, list)
        return list
    }

    static func reset() { cache = nil }

    static func parse(_ data: Data) -> [WildSpecies] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return raw.compactMap { d in
            guard let id = d["id"] as? Int, id > 0, let name = d["name"] as? String, !name.isEmpty,
                  let stats = d["stats"] as? [Int], stats.count == 6, stats.allSatisfy({ (1...999).contains($0) }),
                  let capture = d["capture"] as? Int, (1...255).contains(capture) else { return nil }
            let moves: [WildMove] = (d["moves"] as? [[Any]] ?? []).prefix(12).compactMap { m in
                guard m.count >= 7, let n = m[0] as? String, let t = m[1] as? String, let power = m[2] as? Int, (1...250).contains(power),
                      let acc = m[3] as? Int, let cls = m[4] as? String, let pri = m[5] as? Int, let i = (m[6] as? String).flatMap(MoveIntent.init) else { return nil }
                return WildMove(name: String(n.prefix(30)), type: t, power: power, accuracy: max(1, min(acc, 100)), physical: cls == "physical", priority: pri, intent: i)
            }
            return WildSpecies(id: id, name: String(name.prefix(30)), types: Array((d["types"] as? [String] ?? []).prefix(2)), stats: stats, captureRate: capture,
                               legendary: d["legendary"] as? Bool ?? false, mythical: d["mythical"] as? Bool ?? false, baby: d["baby"] as? Bool ?? false,
                               stage: max(0, min(d["stage"] as? Int ?? 0, 2)), moves: moves)
        }
    }
}

/// How often a species turns up. The games' capture rate (3...255) stands in for rarity, evolved forms are rarer, and babies, legendaries and
/// mythicals never appear at random.
enum Rarity: String, CaseIterable {
    case common, uncommon, rare, veryRare

    static let exponent = 0.8
    static let stageFactor = [1.0, 0.6, 0.35]

    static func spawns(_ s: WildSpecies) -> Bool { !(s.baby || s.legendary || s.mythical) }

    /// 100 for a basic species with capture rate 255; 0 for one that never spawns.
    static func weight(_ s: WildSpecies) -> Double {
        guard spawns(s) else { return 0 }
        return pow(Double(s.captureRate) / 255, exponent) * 100 * stageFactor[s.stage]
    }

    /// The tier of a weight. With the whole dex these cut-offs give about 60 / 24 / 11 / 5 percent of spawns.
    static func of(_ s: WildSpecies) -> Rarity {
        let w = weight(s)
        return w >= 70 ? .common : w >= 24 ? .uncommon : w >= 9 ? .rare : .veryRare
    }
}

/// The last spawns, so nothing turns up twice in a row or again within the next 20.
struct SpawnHistory: Equatable {
    static let length = 20
    private(set) var ids: [Int] = []

    init(_ ids: [Int] = []) { self.ids = Array(ids.suffix(Self.length)) }

    mutating func add(_ id: Int) {
        ids.append(id)
        if ids.count > Self.length { ids.removeFirst(ids.count - Self.length) }
    }
}

enum Spawner {
    /// A legendary or mythical one, any of them equally; the recent ones and `excluding` stay away.
    static func rollLegendary<G: RandomNumberGenerator>(_ species: [WildSpecies], history: SpawnHistory, excluding: Set<Int> = [], using rng: inout G) -> WildSpecies? {
        let recent = Set(history.ids)
        return species.filter { ($0.legendary || $0.mythical) && !excluding.contains($0.id) && !recent.contains($0.id) }.randomElement(using: &rng)
    }

    /// One weighted pick. `excluding` is what must not appear (the buddy on the bar; later, what is already caught). The history gives way only when
    /// nothing else is left; `excluding` never does. nil when nothing can spawn.
    static func roll<G: RandomNumberGenerator>(_ species: [WildSpecies], history: SpawnHistory, excluding: Set<Int> = [],
                                              boost: (WildSpecies) -> Double = { _ in 1 }, using rng: inout G) -> WildSpecies? {
        let open = species.filter { Rarity.spawns($0) && !excluding.contains($0.id) }
        let recent = Set(history.ids)
        let fresh = open.filter { !recent.contains($0.id) }
        let pool = fresh.isEmpty ? open.filter { $0.id != history.ids.last } : fresh
        let weights = pool.map { Rarity.weight($0) * boost($0) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return nil }
        var at = Double.random(in: 0..<total, using: &rng)
        for (s, w) in zip(pool, weights) {
            at -= w
            if at < 0 { return s }
        }
        return pool.last
    }
}

/// A repeatable generator (SplitMix64) for tests and, later, battles.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// What a pack's animation can stand for, by its SpriteCollab name. A name that is not listed is the species' own (a signature animation).
enum AnimFamily: String {
    case melee, slash, ranged, burst, sound, setup, flourish, reaction, ambient, signature

    private static let names: [AnimFamily: [String]] = [
        .melee: ["Attack", "Strike", "QuickStrike", "MultiStrike", "Punch", "Jab", "Kick", "Uppercut", "Chop", "Slap", "Stomp", "Slam", "Lick", "Bite", "TailWhip",
                 "LeapForth", "Ricochet"],
        .slash: ["Slice", "Scratch", "MultiScratch", "Swing"],
        .ranged: ["Shoot", "Emit", "SpAttack", "Shock", "Gas"],
        .burst: ["Rumble", "Shake", "Swell"],
        .sound: ["Sing", "Sound"],
        .setup: ["Charge", "DeepBreath", "Pose", "RearUp", "Withdraw"],
        .flourish: ["Rotate", "Twirl", "Double", "Dance", "FlapAround", "Appeal", "Hop", "Nod", "LookUp", "Head", "Wiggle", "Eat", "Float", "Hover"],
        .reaction: ["Hurt", "Pain", "Sleep", "Faint", "Fainted", "Cringe", "Tumble", "TumbleBack", "HitGround", "Trip", "LostBalance", "Sink", "Pull"],
        .ambient: ["Walk", "Idle", "Sit", "Laying", "Wake", "EventSleep"],
    ]
    private static let byName: [String: AnimFamily] = names.reduce(into: [:]) { d, e in for n in e.value { d[n] = e.key } }

    static func of(_ name: String) -> AnimFamily { byName[name] ?? .signature }

    /// The families that suit a move, best first. Signature animations are handed out separately (one per move, strongest first).
    static func preferred(for intent: MoveIntent) -> [AnimFamily] {
        switch intent {
        case .melee, .heavy: return [.melee, .slash]
        case .slash: return [.slash, .melee]
        case .ranged, .beam: return [.ranged, .setup]
        case .burst: return [.burst, .ranged]
        case .sound: return [.sound, .ranged]
        }
    }
}
