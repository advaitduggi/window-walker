import AppKit

/// The Wardrobe: pair a buddy with an app and the sprite swaps ("Go, X!") whenever you switch to that app, and returns to your
/// usual buddy for every other app. Event-driven (app activation) and debounced, so Cmd-Tabbing through apps doesn't spam throws.
extension AppDelegate {
    var pairings: [String: String] { defaults.dictionary(forKey: "wardrobe") as? [String: String] ?? [:] }

    func setPairing(_ bundle: String, _ path: String?) {
        var p = pairings
        p[bundle] = path
        defaults.set(p, forKey: "wardrobe")
    }

    func spriteName(_ path: String?) -> String {
        path.map { spriteDisplayName($0) } ?? "your buddy"
    }

    func appName(_ bundle: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) { return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "") }
        return bundle
    }

    /// The app the menu is about (the one you were just in; WindowWalker itself never counts).
    var menuTargetApp: (id: String, name: String)? {
        if let f = NSWorkspace.shared.frontmostApplication, let id = f.bundleIdentifier, id != Bundle.main.bundleIdentifier { return (id, f.localizedName ?? id) }
        return lastApp
    }

    /// An app came to the front: swap to its paired buddy (or back to the usual one), after a short pause.
    func wardrobeActivate(_ bundle: String) {
        wardrobeWork?.cancel()
        guard wardrobeOn, enabled else { return }
        let paired = pairings[bundle].flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        guard let target = paired ?? displayProfileSprite ?? homeSprite, target != spritePath else { return }
        let w = DispatchWorkItem { [weak self] in self?.useSprite(target, manual: false) }
        wardrobeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + wardrobeDelay, execute: w)
    }

    @objc func togglePair() {
        guard let app = menuTargetApp, let path = spritePath else { return }
        if pairings[app.id] == path { setPairing(app.id, nil) } else { setPairing(app.id, path) }
        wardrobeActivate(app.id)
    }

    @objc func removePairing(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { setPairing(id, nil); wardrobeActivate(lastApp?.id ?? "") }
    }

    @objc func clearPairings() {
        defaults.removeObject(forKey: "wardrobe")
        wardrobeActivate(lastApp?.id ?? "")
    }

    func setWardrobe(_ on: Bool) {
        wardrobeOn = on
        defaults.set(on, forKey: "wardrobeOn")
        wardrobeWork?.cancel()
        if on { if let id = menuTargetApp?.id { wardrobeActivate(id) } } else if let home = displayProfileSprite ?? homeSprite, home != spritePath { useSprite(home, manual: false) }
    }
}
