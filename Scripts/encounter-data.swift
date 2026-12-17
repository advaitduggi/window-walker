// encounter-data: writes encounters.json (next to pokedex.json) from PokeAPI's open csv files: what the wild-encounter feature needs per species.
// Usage: encounter-data <cacheDir with the csv files> <outDir>     (run by Scripts/fetch-pokemon.sh; nothing here goes into the app bundle)
//
// Per species: id, name, types, base stats [hp, atk, def, spa, spd, spe], capture rate, legendary / mythical / baby, evolution stage
// (0 basic or single, 1 middle, 2 final) and up to 12 damaging moves [name, type, power, accuracy, "physical"|"special", priority, intent].
// The first four moves are the ones the Pokémon fights with: two of its own types, one coverage, one quick cheap one.
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 2 else { print("usage: encounter-data <cacheDir> <outDir>"); exit(2) }
let cache = URL(fileURLWithPath: args[0]), out = URL(fileURLWithPath: args[1])
let lastSpecies = 1025

func rows(_ name: String, _ body: @escaping ([Substring]) -> Void) {
    guard let text = try? String(contentsOf: cache.appendingPathComponent(name + ".csv"), encoding: .utf8) else { print("missing \(name).csv"); exit(1) }
    var first = true
    text.enumerateLines { line, _ in
        if first { first = false; return }
        body(line.split(separator: ",", omittingEmptySubsequences: false))
    }
}

var typeName: [Int: String] = [:]
rows("types") { r in if let id = Int(r[0]) { typeName[id] = String(r[1]) } }
var types: [Int: [(Int, Int)]] = [:]   // pokemon -> (slot, type)
rows("pokemon_types") { r in if let p = Int(r[0]), let t = Int(r[1]), let s = Int(r[2]) { types[p, default: []].append((s, t)) } }
var stats: [Int: [Int]] = [:]
rows("pokemon_stats") { r in
    guard let p = Int(r[0]), p <= lastSpecies, let s = Int(r[1]), (1...6).contains(s), let v = Int(r[2]) else { return }
    stats[p, default: [0, 0, 0, 0, 0, 0]][s - 1] = v
}
var names: [Int: String] = [:]
rows("pokemon_species_names") { r in if r.count >= 3, r[1] == "9", let id = Int(r[0]) { names[id] = String(r[2]) } }

struct Species { var capture = 0, legendary = false, mythical = false, baby = false, parent: Int? }
var species: [Int: Species] = [:]
// columns: id,identifier,generation_id,evolves_from_species_id,evolution_chain_id,color_id,shape_id,habitat_id,gender_rate,capture_rate,base_happiness,is_baby,
//          hatch_counter,has_gender_differences,growth_rate_id,forms_switchable,is_legendary,is_mythical,...
rows("pokemon_species") { r in
    guard r.count > 17, let id = Int(r[0]), id <= lastSpecies else { return }
    species[id] = Species(capture: Int(r[9]) ?? 0, legendary: r[16] == "1", mythical: r[17] == "1", baby: r[11] == "1", parent: Int(r[3]))
}
// A baby does not count as an earlier stage: babies never spawn, so Pikachu is the basic one a player meets.
let parents = Set(species.values.compactMap { s -> Int? in s.parent })
func stage(_ id: Int) -> Int {
    guard let p = species[id]?.parent, species[p]?.baby != true else { return 0 }
    return parents.contains(id) ? 1 : 2
}

struct Move { var id: Int, identifier: String, type: Int, power: Int, accuracy: Int, priority: Int, target: Int, physical: Bool }
var moves: [Int: Move] = [:]
// columns: id,identifier,generation_id,type_id,power,pp,accuracy,priority,target_id,damage_class_id,...
rows("moves") { r in
    guard r.count > 9, let id = Int(r[0]), id < 10000, let type = Int(r[3]), type <= 18, let power = Int(r[4]), (1...150).contains(power),
          let cls = Int(r[9]), cls == 2 || cls == 3 else { return }
    moves[id] = Move(id: id, identifier: String(r[1]), type: type, power: power, accuracy: Int(r[6]) ?? 100, priority: Int(r[7]) ?? 0, target: Int(r[8]) ?? 10, physical: cls == 2)
}
var moveName: [Int: String] = [:]
rows("move_names") { r in if r.count >= 3, r[1] == "9", let id = Int(r[0]) { moveName[id] = String(r[2]) } }
var flags: [Int: Set<Int>] = [:]
rows("move_flag_map") { r in if let m = Int(r[0]), let f = Int(r[1]) { flags[m, default: []].insert(f) } }

// pokemon_id,version_group_id,move_id,...: the moves of the newest game each species is in.
var learned: [Int: [Int: Set<Int>]] = [:]
rows("pokemon_moves") { r in
    guard let p = Int(r[0]), p <= lastSpecies, let v = Int(r[1]), let m = Int(r[2]) else { return }
    learned[p, default: [:]][v, default: []].insert(m)
}

let slashWords = ["slash", "cut", "claw", "scissor", "blade", "cleave", "razor-shell"]
/// What kind of animation a move wants (Encounter.swift's MoveIntent).
func intent(_ m: Move) -> String {
    let f = flags[m.id] ?? []
    if f.contains(9) { return "sound" }
    if m.target == 9 || m.target == 11 { return "burst" }                     // hits all opponents / all other Pokémon
    if f.contains(17) || f.contains(18) { return "beam" }                     // pulse, ballistics
    if slashWords.contains(where: { m.identifier.contains($0) }) && m.physical { return "slash" }
    if f.contains(1) { return m.physical && m.power >= 90 ? "heavy" : "melee" }   // contact
    return "ranged"
}
// Moves that need a second turn, spend the user or only work in special cases would make a short turn-based fight odd.
let skip: Set<String> = ["focus-punch", "dream-eater", "last-resort", "synchronoise", "belch", "snore", "steel-roller", "poltergeist", "future-sight", "doom-desire",
                         "self-destruct", "explosion", "upper-hand", "sucker-punch", "misty-explosion", "steel-beam", "mind-blown", "burn-up", "double-shock", "fake-out", "first-impression"]

var doc: [[String: Any]] = []
var short = 0
for id in species.keys.sorted() {
    guard let s = species[id], let st = stats[id], let name = names[id] else { continue }
    let own = (types[id] ?? []).sorted { $0.0 < $1.0 }.map { $0.1 }
    let pool: [Int] = learned[id].flatMap { $0.max { $0.key < $1.key }?.value }.map { Array($0) } ?? []
    let cands = pool.compactMap { moves[$0] }.filter { m in
        !skip.contains(m.identifier) && !(flags[m.id]?.contains(2) ?? false) && !(flags[m.id]?.contains(3) ?? false)   // charge, recharge
    }
    // Expected damage with this species' own attack stats and its type bonus.
    func score(_ m: Move) -> Double {
        Double(m.power) * Double(m.accuracy) / 100 * Double(m.physical ? st[1] : st[3]) * (own.contains(m.type) ? 1.5 : 1)
    }
    let ranked = cands.sorted { score($0) != score($1) ? score($0) > score($1) : $0.id < $1.id }
    var picks: [Move] = []
    func take(_ m: Move?) { if let m, !picks.contains(where: { $0.id == m.id }), picks.count < 4 { picks.append(m) } }
    // two of its own types (one per type when it has two)
    for t in own { take(ranked.first { $0.type == t }) }
    take(ranked.first { m in own.contains(m.type) && !picks.contains { $0.id == m.id } })
    // coverage: the best move of another type
    take(ranked.first { !own.contains($0.type) })
    // a quick cheap one: priority first, else a weak accurate move
    take(ranked.first { m in m.priority > 0 && !picks.contains { $0.id == m.id } }
         ?? ranked.last { m in m.power <= 60 && m.accuracy >= 95 && !picks.contains { $0.id == m.id } })
    for m in ranked { take(m) }
    if picks.count < 4 { short += 1 }
    var list = picks
    for m in ranked where list.count < 12 && !list.contains(where: { $0.id == m.id }) { list.append(m) }
    var entries = list.map { [moveName[$0.id] ?? $0.identifier, typeName[$0.type] ?? "normal", $0.power, $0.accuracy, $0.physical ? "physical" : "special", $0.priority, intent($0)] as [Any] }
    if entries.isEmpty { entries = [["Tackle", "normal", 40, 100, "physical", 0, "melee"] as [Any]] }   // Ditto, Metapod and the like: everyone can fight
    doc.append(["id": id, "name": name, "types": own.compactMap { typeName[$0] }, "stats": st, "capture": s.capture,
                "legendary": s.legendary, "mythical": s.mythical, "baby": s.baby, "stage": stage(id),
                "moves": entries])
}
guard let data = try? JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys]) else { exit(1) }
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
do { try data.write(to: out.appendingPathComponent("encounters.json"), options: .atomic) } catch { print("cannot write encounters.json: \(error)"); exit(1) }
print("encounters.json: \(doc.count) species, \(data.count / 1024) KB, \(short) with fewer than 4 damaging moves")
