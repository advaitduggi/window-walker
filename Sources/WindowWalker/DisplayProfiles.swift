import AppKit

/// Buddy profiles per display. The buddy walks the main display, so "which display it is on" is whichever display is the main one right
/// now (the laptop panel alone, or an external monitor once the lid is shut or the dock is in use). A profile is the buddy chosen for a
/// display (its speed, size and looks are the buddy's own saved ones); whenever the main display changes the matching profile is applied,
/// and a display without one goes back to the usual buddy. Event-driven: only the screen-parameter notification looks at it.
extension AppDelegate {
    /// Stable id and friendly name of the main display.
    var mainDisplay: (id: String, name: String)? {
        guard let s = NSScreen.screens.first, let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let did = CGDirectDisplayID(num.uint32Value)
        let id = CGDisplayCreateUUIDFromDisplayID(did).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "display-\(did)"
        return (id, s.localizedName)
    }

    /// `[display id: [path, name]]`, kept in defaults.
    var displayProfiles: [String: [String]] { defaults.dictionary(forKey: "displayProfiles") as? [String: [String]] ?? [:] }

    /// The buddy saved for the main display right now (nil = none, or its file is gone).
    var displayProfileSprite: String? {
        guard let d = mainDisplay, let p = displayProfiles[d.id]?.first, FileManager.default.fileExists(atPath: p) else { return nil }
        return p
    }

    func saveDisplayProfile() {
        guard let d = mainDisplay, let path = spritePath else { return }
        var all = displayProfiles
        all[d.id] = [path, d.name]
        defaults.set(all, forKey: "displayProfiles")
    }

    func removeDisplayProfile(_ id: String) {
        var all = displayProfiles
        all[id] = nil
        defaults.set(all, forKey: "displayProfiles")
        if id == mainDisplay?.id { applyDisplayProfile(force: true) }
    }

    /// Swaps to the main display's buddy (or back to the usual one). Does nothing unless the main display changed (or `force`).
    func applyDisplayProfile(force: Bool = false) {
        guard let d = mainDisplay else { return }
        if !force, d.id == lastDisplayID { return }
        lastDisplayID = d.id
        guard enabled else { return }
        guard let target = displayProfileSprite ?? (profileApplied ? homeSprite : nil), target != spritePath else { profileApplied = displayProfileSprite != nil; return }
        profileApplied = displayProfileSprite != nil
        useSprite(target, manual: false)
    }
}
