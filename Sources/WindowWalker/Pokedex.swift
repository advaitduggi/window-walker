import AppKit

/// Pokédex data for the buddy picker: number, species, types and generation per Pokémon, read from `pokedex.json` in the Pokémon
/// sprites folder (written by `Scripts/fetch-pokemon.sh` from PokeAPI's open data). It is read when the picker opens and dropped when
/// the panel closes; without the file the Pokémon are simply listed like any other buddies.
struct PokedexEntry: Equatable {
    let id: Int
    let name: String
    let genus: String
    let types: [String]
    let generation: Int

    var number: String { String(format: "%03d", id) }
    var generationName: String {
        let roman = ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"]
        return generation > 0 && generation < roman.count ? "Generation \(roman[generation])" : ""
    }
}

enum Pokedex {
    private static var cache: (byName: [String: PokedexEntry], longest: [PokedexEntry])?

    static func folderURL() -> URL {
        #if SELFTEST
        if let d = ProcessInfo.processInfo.environment["WW_POKEDEX_DIR"] { return URL(fileURLWithPath: d) }
        #endif
        return URL(fileURLWithPath: spritesDir).appendingPathComponent("Pokémon")
    }

    private static func load() -> (byName: [String: PokedexEntry], longest: [PokedexEntry]) {
        if let cache { return cache }
        var byName: [String: PokedexEntry] = [:]
        if let data = FileManager.default.contents(atPath: folderURL().appendingPathComponent("pokedex.json").path),
           data.count < 4_000_000,
           let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for d in raw {
                guard let id = d["id"] as? Int, id > 0, let name = d["name"] as? String, !name.isEmpty else { continue }
                let types = (d["types"] as? [String] ?? []).prefix(2).map { String($0.prefix(20)) }
                let e = PokedexEntry(id: id, name: name, genus: String((d["genus"] as? String ?? "").prefix(60)), types: Array(types),
                                     generation: (d["generation"] as? Int) ?? 0)
                byName[name.lowercased()] = e
            }
        }
        let value = (byName, byName.values.sorted { $0.name.count > $1.name.count })
        cache = value
        return value
    }

    /// Frees the table (the panel closed).
    static func reset() { cache = nil }

    static var isAvailable: Bool { !load().byName.isEmpty }

    /// The entry for a buddy's display name: an exact species name, or the longest species name inside it ("Origin Forme Giratina").
    static func entry(forSpriteNamed name: String) -> PokedexEntry? {
        let t = load()
        let lower = name.lowercased()
        if let e = t.byName[lower] { return e }
        return t.longest.first { $0.name.count >= 4 && lower.contains($0.name.lowercased()) }
    }

    /// The colour of a type's pill.
    static func color(forType type: String) -> NSColor {
        let hex: [String: UInt32] = ["normal": 0xA8A77A, "fire": 0xEE8130, "water": 0x6390F0, "electric": 0xF7D02C, "grass": 0x7AC74C,
                                     "ice": 0x96D9D6, "fighting": 0xC22E28, "poison": 0xA33EA1, "ground": 0xE2BF65, "flying": 0xA98FF3,
                                     "psychic": 0xF95587, "bug": 0xA6B91A, "rock": 0xB6A136, "ghost": 0x735797, "dragon": 0x6F35FC,
                                     "dark": 0x705746, "steel": 0xB7B7CE, "fairy": 0xD685AD]
        let v = hex[type] ?? 0x888888
        return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

/// A small coloured type pill ("ELECTRIC").
func typePill(_ type: String, height: CGFloat = 16) -> NSImage {
    let text = type.uppercased()
    let font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white, .kern: 0.4]
    let size = (text as NSString).size(withAttributes: attrs)
    let w = ceil(size.width) + 14
    return NSImage(size: NSSize(width: w, height: height), flipped: false) { r in
        Pokedex.color(forType: type).setFill()
        NSBezierPath(roundedRect: r, xRadius: height / 2, yRadius: height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: 7, y: (height - size.height) / 2), withAttributes: attrs)
        return true
    }
}
