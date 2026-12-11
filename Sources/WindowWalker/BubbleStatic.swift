import AppKit

/// The chat bubble stays where the WALK has it, in every animation. Only a variation whose bubble the user changed in the studio and saved is "custom"
/// (`bubbleCustom` default: `[sprite path: [variation key]]`); it keeps its own dx / dy / scale / flip, measured from the same anchor (the walk's).
/// Everything else follows the bar's live values (`Walker.bubbleProvider` returns nil for it).
extension AppDelegate {
    func bubbleCustomKeys(_ path: String?) -> Set<String> {
        guard let path, let all = defaults.dictionary(forKey: "bubbleCustom") as? [String: [String]] else { return [] }
        return Set(all[path] ?? [])
    }

    func setBubbleCustom(_ path: String, _ keys: Set<String>) {
        var all = defaults.dictionary(forKey: "bubbleCustom") as? [String: [String]] ?? [:]
        all[path] = keys.isEmpty ? nil : keys.sorted()
        defaults.set(all, forKey: "bubbleCustom")
    }

    /// One time (`bubbleStaticV1`): which saved variations count as custom, and their dy converted so they stay where they were on screen.
    /// Old rule: a variation's bubble sat at `offset + min(size, topVisible) - 17 + dy` above the stand line of ITS OWN picture. New rule: the walk's anchor.
    /// A variation is custom only if its stored bubble numbers (nudge x / y, scale, flip) differ from the walk entry's. The sideways correction the old code
    /// applied for a wider picture (`artShift`) depended on picture widths that are not cheaply known here, so dx is left as stored; dy, which matters most, is converted.
    func migrateBubbleStatic() {
        guard !defaults.bool(forKey: "bubbleStaticV1") else { return }
        defaults.set(true, forKey: "bubbleStaticV1")
        guard let all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] else { return }
        let screen = NSScreen.screens.first
        let screenTop = screen?.frame.maxY ?? 0, visTop = screen?.visibleFrame.maxY ?? 0
        func height(_ size: Double, _ offset: Double) -> Double {   // offset + min(size, topVisible)
            let topVisible = screenTop - (visTop - 2 + offset)
            return offset + min(size, topVisible)
        }
        var looks = all, custom = defaults.dictionary(forKey: "bubbleCustom") as? [String: [String]] ?? [:]
        for (path, entries) in all {
            guard let w = entries["walk"], w.count > 6 else { continue }
            for (key, d) in entries where key != "walk" && d.count > 6 {
                let differs = abs(d[2] - w[2]) > 0.01 || abs(d[3] - w[3]) > 0.01 || abs(d[4] - w[4]) > 0.001 || (d[6] > 0) != (w[6] > 0)
                guard differs else { continue }
                var nd = d
                nd[3] = d[3] + height(d[0], d[1]) - height(w[0], w[1])
                looks[path]?[key] = nd
                custom[path, default: []].append(key)
            }
        }
        defaults.set(looks, forKey: "variantLooks")
        defaults.set(custom, forKey: "bubbleCustom")
    }
}
