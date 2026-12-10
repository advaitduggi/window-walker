import AppKit

/// The user's edits of one animation's pictures (the studio's "Edit sprite frames", opened from an animation tile's right-click menu): the order the pictures play in (deleted ones left out,
/// duplicated ones twice), a size and position for each picture, and where in that order the animation starts and stops. Nothing is shortened
/// on its own: the full animation plays with these changes. Kept per sprite and animation in the `frameEdits` default:
/// `[sprite path: [animation key: ["seq": [Int], "start": Int, "end": Int, "adj": [[Double]]]]]`.
struct FrameEdit: Equatable {
    var seq: [Int]          // original picture numbers, in playing order
    var start: Int          // first position played
    var end: Int            // last position played
    var adj: [[Double]]     // per position: [scale, dx, dy]; dx / dy are fractions of the picture's width / height (dy up), scale about the feet

    static let plain: [Double] = [1, 0, 0]
    func adjustment(_ i: Int) -> [Double] { adj.indices.contains(i) ? adj[i] : Self.plain }
    var allPlain: Bool { adj.allSatisfy { $0 == Self.plain } }
    var range: ClosedRange<Int>? { seq.isEmpty ? nil : min(max(start, 0), seq.count - 1)...min(max(end, 0), seq.count - 1) }

    /// The picture drawn smaller or larger about its bottom centre and moved, on a canvas of the same size.
    static func adjusted(_ img: CGImage, _ a: [Double]) -> CGImage {
        guard a.count == 3, a != plain else { return img }
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.interpolationQuality = .none
        let s = max(a[0], 0.05), dw = Double(w) * s, dh = Double(h) * s
        ctx.draw(img, in: CGRect(x: (Double(w) - dw) / 2 + a[1] * Double(w), y: a[2] * Double(h), width: dw, height: dh))
        return ctx.makeImage() ?? img
    }

    /// The sprite as this edit plays it: the chosen stretch of the chosen order with each picture's own size and position.
    func apply(to sprite: Sprite) -> Sprite {
        guard let r = range, seq.allSatisfy({ $0 >= 0 && $0 < sprite.frames.count }) else { return sprite }
        var sp = sprite
        let f = sprite.layerWidth.map { sprite.size.width / $0 } ?? 1   // on a wider canvas a sideways move is a smaller share of the picture
        sp.frames = r.map { i -> CGImage in var a = adjustment(i); if a.count == 3 { a[1] *= Double(f) }; return Self.adjusted(sprite.frames[seq[i]], a) }
        sp.delays = r.map { sprite.delays[seq[$0]] }
        return sp
    }
}

extension AppDelegate {
    /// The key a frame edit is stored under for the art FILE it was made on: the bare animation key for the side-view file (so older saved edits keep
    /// working there), `"<key>@<row>"` for an angled file (`angles/<key>-<row>.gif`). Edits are per picture list, so each direction has its own.
    static func editKey(_ key: String, file: String) -> String {
        let u = URL(fileURLWithPath: file)
        guard u.deletingLastPathComponent().lastPathComponent == "angles" else { return key }
        let name = u.deletingPathExtension().lastPathComponent
        guard name.hasPrefix(key + "-"), let row = Int(name.dropFirst(key.count + 1)) else { return key }
        return "\(key)@\(row)"
    }

    func frameEdit(_ path: String?, _ key: String) -> FrameEdit? {
        guard let path, let all = defaults.dictionary(forKey: "frameEdits") as? [String: [String: [String: Any]]], let d = all[path]?[key],
              let seq = d["seq"] as? [Int], let s = d["start"] as? Int, let e = d["end"] as? Int, !seq.isEmpty else { return nil }
        return FrameEdit(seq: seq, start: s, end: e, adj: d["adj"] as? [[Double]] ?? [])
    }

    func setFrameEdit(path: String, key: String, _ edit: FrameEdit?) {
        var all = defaults.dictionary(forKey: "frameEdits") as? [String: [String: [String: Any]]] ?? [:]
        if let edit { all[path, default: [:]][key] = ["seq": edit.seq, "start": edit.start, "end": edit.end, "adj": edit.adj] }
        else { all[path]?[key] = nil; if all[path]?.isEmpty == true { all[path] = nil } }
        defaults.set(all, forKey: "frameEdits")
    }

    /// The sprite with the user's picture edits applied (the same sprite when there are none, or they do not fit it).
    func applyFrameEdit(_ sprite: Sprite, path: String?, key: String) -> Sprite {
        guard let e = frameEdit(path, key), !sprite.frames.isEmpty else { return sprite }
        return e.apply(to: sprite)
    }
}
