import AppKit

/// Shiny mode: the same Pokémon in its alternate colours. A pack that has shiny art carries a `shiny/` folder that mirrors its own layout
/// (`walk.gif`, `idle.gif`, `anims/…`, `angles/…`, written by `Scripts/pokemon-sprites.swift` from SpriteCollab's `0000/0001` sheets). The
/// folder is never listed as a buddy. `Shiny.resolve` is the ONE place that decides which file is drawn: `loadSprite` and the sprite cache call
/// it, so every animation, mood, extra and angle follows, the cache keys (they are the resolved paths) never mix the two, and the saved
/// looks apply unchanged (the sheets have the same geometry; `PackMeta` falls back to the normal pack's `meta.json`).
enum Shiny {
    /// Pack folders that show shiny right now (the buddies with the switch on, plus a lucky shiny of this session).
    static var dirs = Set<String>()

    /// The pack folder a picture belongs to: its own folder, or the parent of `angles` / `anims`.
    static func packDir(of file: String) -> String {
        let dir = (file as NSString).deletingLastPathComponent
        let name = (dir as NSString).lastPathComponent
        return name == "angles" || name == "anims" ? (dir as NSString).deletingLastPathComponent : dir
    }

    /// The shiny twin of a picture when its pack shows shiny and the twin exists, else the picture itself.
    static func resolve(_ file: String) -> String {
        guard !dirs.isEmpty else { return file }
        let pack = packDir(of: file)
        guard dirs.contains(pack), (pack as NSString).lastPathComponent != "shiny" else { return file }
        let rel = String(file.dropFirst(pack.count))   // "/walk.gif", "/angles/walk-3.gif"
        let twin = pack + "/shiny" + rel
        return FileManager.default.fileExists(atPath: twin) ? twin : file
    }

    /// The shiny twin of a portrait (`<pack>/portrait.png`, `<pack>/portraits/<emotion>.png`) when the pack shows shiny and has one (`shiny/portrait.png`,
    /// `shiny/portraits/<emotion>.png`), else the normal portrait.
    static func portrait(_ url: URL) -> URL {
        guard !dirs.isEmpty else { return url }
        var pack = url.deletingLastPathComponent(), rel = url.lastPathComponent
        if pack.lastPathComponent == "portraits" { rel = "portraits/" + rel; pack = pack.deletingLastPathComponent() }
        guard dirs.contains(pack.path) else { return url }
        let twin = pack.appendingPathComponent("shiny").appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: twin.path) ? twin : url
    }

    /// Whether a buddy (identified by its walk picture) has shiny art at all.
    static func hasArt(_ walk: String) -> Bool {
        let pack = packDir(of: walk)
        return packWalk(in: URL(fileURLWithPath: pack + "/shiny")) != nil
    }
}

extension AppDelegate {
    var shinyFlags: [String: Bool] { defaults.dictionary(forKey: "shiny") as? [String: Bool] ?? [:] }
    func isShiny(_ path: String?) -> Bool { path.map { shinyFlags[$0] == true } ?? false }
    func hasShinyArt(_ path: String?) -> Bool { path.map(Shiny.hasArt) ?? false }

    /// Recomputes which packs show shiny (the switch on, or a lucky shiny of this session).
    func syncShiny() {
        var dirs = Set<String>()
        for (p, on) in shinyFlags where on { dirs.insert(Shiny.packDir(of: p)) }
        for p in shinyNow { dirs.insert(Shiny.packDir(of: p)) }
        guard dirs != Shiny.dirs else { return }
        Shiny.dirs = dirs
        SpriteCache.shared.clear(); ThumbCache.drop()
    }

    /// The per-buddy switch. Reloads the picture and the pack; the studio's staged edits are kept (the looks are shared).
    func setShiny(_ on: Bool, for path: String?) {
        guard let path, !on || hasShinyArt(path) else { return }
        var all = shinyFlags
        if on { all[path] = true } else { all[path] = nil }
        defaults.set(all, forKey: "shiny")
        syncShiny()
        if path == spritePath { reloadSprite(); installPack(path) }
        panel.reload()
        NotificationCenter.default.post(name: .shinyChanged, object: nil)
    }

    // MARK: The lucky shiny

    /// 1 in this many (`shinyOdds`, not in the UI: `defaults write local.windowwalker shinyOdds -int 1` to see it every time).
    var shinyOdds: Int { Int(stored(defaults.object(forKey: "shinyOdds"), 1...4096, 512)) }
    var shinyDex: [String: Bool] { defaults.dictionary(forKey: "shinySeen") as? [String: Bool] ?? [:] }
    /// The Pokédex number (as text) a lucky shiny is remembered under.
    func shinyKey(_ path: String) -> String { Pokedex.entry(forSpriteNamed: spriteDisplayName(path)).map { String($0.id) } ?? spriteDisplayName(path) }
    func shinySeen(_ path: String) -> Bool { shinyDex[shinyKey(path)] == true }

    /// Rolls once for one appearance of a buddy (launch, a swap, "Go, X!"). A hit makes it shiny until the next swap or relaunch; never saved as its setting.
    /// Returns whether it hit; the sparkle and the bubble come from `announceLuckyShiny` once the buddy is out.
    @discardableResult
    func rollLuckyShiny(_ path: String) -> Bool {
        shinyNow.removeAll()   // the previous appearance's luck ends here
        defer { syncShiny() }
        guard hasShinyArt(path), !isShiny(path) else { return false }
        guard shinyRandom(shinyOdds) == 0 else { return false }
        shinyNow.insert(path)
        var seen = shinyDex; seen[shinyKey(path)] = true
        defaults.set(seen, forKey: "shinySeen")   // the Pokédex keeps this one for good
        luckyPending = true
        return true
    }

    /// The burst and the "Shiny!" bubble (its sparkle sound goes through the same funnel as every bubble).
    func announceLuckyShiny(after delay: Double) {
        guard luckyPending else { return }
        luckyPending = false
        DispatchQueue.main.asyncAfter(owner: "Shiny.announceLuckyShiny", deadline: .now() + delay) { [weak self] in
            guard let self, self.enabled else { return }
            self.walker.shinySparkle()
            self.walker.handle(.oneShot(Bubble.shinyArt, duration: 2.5))
        }
    }
}

extension Notification.Name { static let shinyChanged = Notification.Name("WindowWalkerShinyChanged") }
