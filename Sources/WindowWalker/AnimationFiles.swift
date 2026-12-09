import AppKit

/// Which art file each animation of a buddy has, and which picture the bar really shows for a direction.
extension AppDelegate {
    /// The animation keys a buddy really has (the studio's names: `walk`, the moods, `x:<Extra>`; a plain sprite has walk and sleep).
    func animationKeys(of path: String) -> Set<String> {
        let moods = packVariants(of: path)
        if moods.isEmpty { return ["walk", "sleep"] }
        var keys: Set<String> = ["walk"]
        for s in moods.keys { keys.insert(s.rawValue) }
        for n in packExtras(for: path).keys where n != "Hop" && n != "Charge" { keys.insert("x:" + n) }
        return keys
    }


    /// The art file of an animation of a buddy (nil when it has none, or when it is only a rotated walk picture).
    func animationFile(of path: String, _ key: String) -> String? {
        if key == "walk" { return path }
        if key.hasPrefix("x:") { return packExtras(for: path)[String(key.dropFirst(2))] }
        return PackState(rawValue: key).flatMap { packVariants(of: path)[$0] }
    }

    /// The picture the bar really shows for an animation turned to a direction (what `variantArt` picks): the pack's own angled art if it has it,
    /// else the opposite direction's art mirrored, else the plain file. Measuring this one (not the side-view file) is what keeps animations that
    /// only exist in the 3/4 view lined up.
    func shownArt(of path: String, _ key: String, face: Int) -> (file: String, mirror: Bool)? {
        guard let base = animationFile(of: path, key) else { return nil }
        guard face != 2, !key.hasPrefix("x:") else { return (base, key == "sleep" && !key.hasPrefix("x:")) }
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
        func angled(_ r: Int) -> String? { let f = dir.appendingPathComponent("\(key)-\(r).gif").path; return FileManager.default.fileExists(atPath: f) ? f : nil }
        if let own = angled(face) { return (own, false) }
        let m = StageView.mirrorRow(face)
        if m != face, let twin = angled(m) { return (twin, true) }
        return (base, AppDelegate.plainMirror(key, face))
    }

}
