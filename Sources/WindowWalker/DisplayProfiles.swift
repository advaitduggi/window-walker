import AppKit

/// A buddy's look per display. Monitors differ in resolution, so the menu bar is a different height and the buddy needs another size there.
/// A profile belongs to one buddy on one display and holds its size, stand height and every animation's own look (`variantLooks`). The buddy
/// walks the main display, so "the display it is on" is whichever display is main now. Whenever the main display or the buddy changes, the
/// profile for that pair is swapped in (the look the buddy had before goes to a baseline and comes back on a display without a profile), so the
/// rest of the app keeps reading and writing the ordinary per-buddy values. Pairing a buddy with an app is separate: it picks the buddy, this
/// picks how that buddy looks on the display it is on. Event-driven: launch, a buddy swap and the screen-parameter notification.
struct LookProfile {
    var size: Double, offset: Double, variants: [String: [Double]]
    init(size: Double, offset: Double, variants: [String: [Double]]) { self.size = size; self.offset = offset; self.variants = variants }
    init?(_ d: Any?) {
        guard let d = d as? [String: Any], let s = d["size"] as? Double, let o = d["offset"] as? Double else { return nil }
        self.init(size: s, offset: o, variants: d["variants"] as? [String: [Double]] ?? [:])
    }
    var dictionary: [String: Any] { ["size": size, "offset": offset, "variants": variants] }
}

extension AppDelegate {
    /// Stable id and friendly name of the main display.
    var mainDisplay: (id: String, name: String)? {
        #if SELFTEST
        if let o = testDisplay { return (o, o) }
        #endif
        guard let s = NSScreen.screens.first, let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let did = CGDirectDisplayID(num.uint32Value)
        let id = CGDisplayCreateUUIDFromDisplayID(did).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "display-\(did)"
        return (id, s.localizedName)
    }

    private func table(_ key: String) -> [String: [String: Any]] { defaults.dictionary(forKey: key) as? [String: [String: Any]] ?? [:] }
    /// `[display id: [sprite path: look]]`, and the display names.
    private var profiles: [String: [String: Any]] { table("displayProfiles") }
    private var displayNames: [String: String] { defaults.dictionary(forKey: "displayNames") as? [String: String] ?? [:] }
    private var baselines: [String: Any] { defaults.dictionary(forKey: "displayBaseline") ?? [:] }
    private var activeDisplay: [String: String] { defaults.dictionary(forKey: "displayActive") as? [String: String] ?? [:] }

    /// The displays this buddy has a profile for, with the size saved on each.
    func profilesOf(_ path: String?) -> [(id: String, name: String, size: Double)] {
        guard let path else { return [] }
        return profiles.compactMap { id, perSprite in LookProfile(perSprite[path]).map { (id, displayNames[id] ?? "Display", $0.size) } }.sorted { $0.name < $1.name }
    }
    func hasProfile(_ path: String?, on id: String?) -> Bool { guard let path, let id else { return false }; return LookProfile(profiles[id]?[path]) != nil }

    /// What the buddy looks like right now (the live values everything else reads).
    private func liveLook(_ path: String) -> LookProfile {
        let st = storedSettings(for: path)
        let size = path == spritePath ? Double(spriteHeight) : (st?.size ?? defaultSize)
        let offset = path == spritePath ? Double(spriteOffset) : (st?.offset ?? 0)
        return LookProfile(size: size, offset: offset, variants: variantLooks(for: path))
    }

    /// Makes `look` the live values of a buddy (and, when it is the one out, applies them to the bar).
    private func setLive(_ path: String, _ look: LookProfile) {
        var all = defaults.dictionary(forKey: "spriteSettings") as? [String: [String: Any]] ?? [:]
        var st = storedSettings(for: path) ?? SpriteSettings(speed: path == spritePath ? Double(walker.speed) : defaultSpeed, size: look.size, offset: look.offset,
                                                             animation: path == spritePath ? animationRate : 1, flip: isFlipped(path), wander: false)
        st.size = look.size; st.offset = look.offset
        all[path] = st.dictionary
        defaults.set(all, forKey: "spriteSettings")
        var v = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
        v[path] = look.variants.isEmpty ? nil : look.variants
        defaults.set(v, forKey: "variantLooks")
        guard path == spritePath else { return }
        applySettings(st)
        reloadSprite(); installPack(path)
        walker.restartWalk()
        settingsWindow?.refreshPreview()
        panel.reload()
    }

    /// Saves (or updates) the current buddy's look for the main display and makes it the one in use there.
    func saveDisplayProfile() {
        guard let d = mainDisplay, let path = spritePath else { return }
        var all = profiles, names = displayNames, base = baselines, active = activeDisplay
        let live = liveLook(path)
        var per = all[d.id] ?? [:]; per[path] = live.dictionary; all[d.id] = per
        names[d.id] = d.name
        if active[path] != d.id { base[path] = live.dictionary; active[path] = d.id }   // before this the live look was the one for displays without a profile
        defaults.set(all, forKey: "displayProfiles"); defaults.set(names, forKey: "displayNames")
        defaults.set(base, forKey: "displayBaseline"); defaults.set(active, forKey: "displayActive")
    }

    func removeDisplayProfile(_ id: String, path: String) {
        var all = profiles
        all[id]?[path] = nil
        if all[id]?.isEmpty == true { all[id] = nil }
        defaults.set(all, forKey: "displayProfiles")
        reconcileDisplayProfile()
    }

    /// Puts the right look on the buddy that is out for the display it is on. Cheap; does nothing when nothing changed.
    func reconcileDisplayProfile() {
        let d = mainDisplay, path = spritePath
        var all = profiles, base = baselines, active = activeDisplay
        var changed = false
        // 1. A profile that is no longer the one in use: keep what was edited under it, bring the baseline back.
        for (p, id) in active where !(p == path && id == d?.id && LookProfile(all[id]?[p]) != nil) {
            if LookProfile(all[id]?[p]) != nil, FileManager.default.fileExists(atPath: p) { var per = all[id] ?? [:]; per[p] = liveLook(p).dictionary; all[id] = per }
            if let b = LookProfile(base[p]) { setLive(p, b) }
            base[p] = nil; active[p] = nil; changed = true
        }
        // 2. The profile for this buddy on this display: swap it in.
        if let d, let path, active[path] != d.id, let prof = LookProfile(all[d.id]?[path]) {
            base[path] = liveLook(path).dictionary; active[path] = d.id; changed = true
            setLive(path, prof)
        }
        if changed {
            defaults.set(all, forKey: "displayProfiles"); defaults.set(base, forKey: "displayBaseline"); defaults.set(active, forKey: "displayActive")
        }
    }
}
