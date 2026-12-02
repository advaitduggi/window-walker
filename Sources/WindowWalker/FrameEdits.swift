import AppKit

/// The user's edits of one animation's pictures (the studio's "Edit sprite frames"): the order the pictures play in (deleted ones left out,
/// duplicated ones twice) and where in that order the animation starts and stops. Nothing is shortened on its own: the full animation plays
/// with these changes. Kept per sprite and animation in the `frameEdits` default: `[sprite path: [animation key: ["seq": [Int], "start": Int, "end": Int]]]`.
struct FrameEdit: Equatable {
    var seq: [Int]      // original picture numbers, in playing order
    var start: Int      // first position played
    var end: Int        // last position played

    var isIdentity: Bool { false }
    func playing() -> [Int] { seq.isEmpty ? [] : Array(seq[min(max(start, 0), seq.count - 1)...min(max(end, 0), seq.count - 1)]) }
}

extension AppDelegate {
    func frameEdit(_ path: String?, _ key: String) -> FrameEdit? {
        guard let path, let all = defaults.dictionary(forKey: "frameEdits") as? [String: [String: [String: Any]]], let d = all[path]?[key],
              let seq = d["seq"] as? [Int], let s = d["start"] as? Int, let e = d["end"] as? Int, !seq.isEmpty else { return nil }
        return FrameEdit(seq: seq, start: s, end: e)
    }

    func setFrameEdit(path: String, key: String, _ edit: FrameEdit?) {
        var all = defaults.dictionary(forKey: "frameEdits") as? [String: [String: [String: Any]]] ?? [:]
        if let edit { all[path, default: [:]][key] = ["seq": edit.seq, "start": edit.start, "end": edit.end] }
        else { all[path]?[key] = nil; if all[path]?.isEmpty == true { all[path] = nil } }
        defaults.set(all, forKey: "frameEdits")
    }

    /// The sprite with the user's picture edits applied (the same sprite when there are none, or they do not fit it).
    func applyFrameEdit(_ sprite: Sprite, path: String?, key: String) -> Sprite {
        guard let e = frameEdit(path, key), !sprite.frames.isEmpty else { return sprite }
        let order = e.playing()
        guard !order.isEmpty, order.allSatisfy({ $0 >= 0 && $0 < sprite.frames.count }) else { return sprite }
        var sp = sprite
        sp.frames = order.map { sprite.frames[$0] }
        sp.delays = order.map { sprite.delays[$0] }
        return sp
    }
}
