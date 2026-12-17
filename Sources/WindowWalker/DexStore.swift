import AppKit

/// What the wild encounters leave behind (stage E2): the species seen in the wild and the ones caught, by Pokédex number. It only fills the
/// Pokédex and trophies; every buddy stays pickable. Defaults: `caught` = `[number: [first: time, count: n, shiny: Bool]]`, `encountered` =
/// `[number]`, `metSpecies` = `[number]` (buddies you have used). Progress like the stats, so Reset All Settings keeps it.
struct CaughtRecord: Equatable {
    var first: Date
    var count: Int
    var shiny: Bool
}

enum DexState { case unknown, seen, caught, shinyCaught }

struct DexStore {
    let defaults: UserDefaults

    var caught: [Int: CaughtRecord] {
        var out: [Int: CaughtRecord] = [:]
        for (k, v) in defaults.dictionary(forKey: "caught") as? [String: [String: Any]] ?? [:] {
            guard let id = Int(k), id > 0 else { continue }
            let t = (v["first"] as? NSNumber)?.doubleValue ?? 0, n = (v["count"] as? NSNumber)?.intValue ?? 1
            out[id] = CaughtRecord(first: Date(timeIntervalSince1970: t.isFinite ? t : 0), count: max(1, min(n, 1_000_000)), shiny: v["shiny"] as? Bool ?? false)
        }
        return out
    }
    var encountered: Set<Int> { Set(defaults.array(forKey: "encountered") as? [Int] ?? []) }
    var met: Set<Int> { Set(defaults.array(forKey: "metSpecies") as? [Int] ?? []) }

    func state(_ id: Int, caught: [Int: CaughtRecord], encountered: Set<Int>) -> DexState {
        if let c = caught[id] { return c.shiny ? .shinyCaught : .caught }
        return encountered.contains(id) ? .seen : .unknown
    }

    func addEncounter(_ id: Int) {
        guard id > 0, !encountered.contains(id) else { return }
        defaults.set((encountered.union([id])).sorted(), forKey: "encountered")
    }

    /// A catch also counts as seen. A shiny one stays shiny in the record.
    func addCatch(_ id: Int, shiny: Bool, at date: Date = Date()) {
        guard id > 0 else { return }
        addEncounter(id)
        var all = defaults.dictionary(forKey: "caught") as? [String: [String: Any]] ?? [:]
        let old = caught[id]
        all[String(id)] = ["first": (old?.first ?? date).timeIntervalSince1970, "count": (old?.count ?? 0) + 1, "shiny": shiny || old?.shiny == true]
        defaults.set(all, forKey: "caught")
    }

    func addMet(_ id: Int) {
        guard id > 0, !met.contains(id) else { return }
        defaults.set(met.union([id]).sorted(), forKey: "metSpecies")
    }

    /// True when every species of some type that can turn up in the wild is caught.
    static func completedType(_ species: [WildSpecies], caught: Set<Int>) -> String? {
        var all: [String: Int] = [:], have: [String: Int] = [:]
        for s in species where Rarity.spawns(s) {
            for t in s.types { all[t, default: 0] += 1; if caught.contains(s.id) { have[t, default: 0] += 1 } }
        }
        return all.keys.sorted().first { (have[$0] ?? 0) == all[$0] }
    }
}

extension AppDelegate {
    var dex: DexStore { DexStore(defaults: defaults) }
    var balls: BallBag { BallBag(defaults: defaults) }

    /// The species number of a buddy, nil for anything that is not a Pokémon.
    func speciesID(_ path: String) -> Int? {
        guard path.contains("/Pok") else { return nil }
        return Pokedex.entry(forSpriteNamed: spriteDisplayName(path))?.id
    }

    /// One-time: the buddies used so far (stored by path) become species numbers. Waits until the Pokédex file exists.
    func migrateMetSpecies() {
        guard !defaults.bool(forKey: "metSpeciesDone"), Pokedex.isAvailable else { return }
        for p in defaults.stringArray(forKey: "seen") ?? [] { if let id = speciesID(p) { dex.addMet(id) } }
        Pokedex.reset()
        defaults.set(true, forKey: "metSpeciesDone")
    }

    /// The one door for a catch (stage E7 calls it): records it and checks the trophies.
    func recordCatch(_ id: Int, shiny: Bool) {
        dex.addCatch(id, shiny: shiny)
        if !defaults.bool(forKey: "dexTypeDone"), dex.caught.count >= 10 {
            let done = DexStore.completedType(EncounterData.species(in: Pokedex.folderURL()), caught: Set(dex.caught.keys)) != nil
            EncounterData.reset()
            if done { defaults.set(true, forKey: "dexTypeDone") }
        }
        checkTrophies()
    }
}
