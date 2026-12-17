import Foundation

/// Per-picture facts the pack generator wrote into `meta.json` (`Scripts/pokemon-sprites.swift`): the canvas, the shrink the picture was drawn with, and
/// where the buddy stands (ground point and body centre, from SpriteCollab's own marker sheets), in pixels of the picture. A pack without the file, or a
/// picture without an entry, is measured from its pixels instead.
enum PackMeta {
    struct Entry { var canvasW: Double, canvasH: Double, fit: Double, groundY: Double?, bodyX: Double?; var rushFrame: Int? = nil, hitFrame: Int? = nil, returnFrame: Int? = nil }

    private static let lock = NSLock()
    private static var cache: [String: (stamp: Date?, files: [String: Entry])] = [:]

    /// The entry for a picture file inside a pack folder (`walk.gif`, `angles/walk-3.gif`, `anims/Attack.gif`), nil if the pack has none.
    static func entry(forFile path: String) -> Entry? {
        var dir = (path as NSString).deletingLastPathComponent
        var rel = (path as NSString).lastPathComponent
        let parent = (dir as NSString).lastPathComponent
        if parent == "angles" || parent == "anims" { rel = parent + "/" + rel; dir = (dir as NSString).deletingLastPathComponent }
        if (dir as NSString).lastPathComponent == "shiny", !FileManager.default.fileExists(atPath: dir + "/meta.json") { dir = (dir as NSString).deletingLastPathComponent }   // the shiny pack reuses the normal one's facts
        let url = dir + "/meta.json"
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url))?[.modificationDate] as? Date
        lock.lock()
        if let c = cache[dir], c.stamp == stamp { lock.unlock(); return c.files[rel] }
        lock.unlock()
        var files: [String: Entry] = [:]
        if stamp != nil, let data = FileManager.default.contents(atPath: url),
           let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let raw = doc["files"] as? [String: [String: Any]] {
            for (k, v) in raw {
                guard let w = (v["canvasW"] as? NSNumber)?.doubleValue, let h = (v["canvasH"] as? NSNumber)?.doubleValue, w > 0, h > 0 else { continue }
                let shadow = v["anchorSource"] as? String == "shadow"
                files[k] = Entry(canvasW: w, canvasH: h, fit: (v["fit"] as? NSNumber)?.doubleValue ?? 1,
                                 groundY: shadow ? (v["groundY"] as? NSNumber)?.doubleValue : nil, bodyX: (v["bodyX"] as? NSNumber)?.doubleValue,
                                 rushFrame: (v["rushFrame"] as? NSNumber)?.intValue, hitFrame: (v["hitFrame"] as? NSNumber)?.intValue, returnFrame: (v["returnFrame"] as? NSNumber)?.intValue)
            }
        }
        lock.lock(); cache[dir] = (stamp, files); lock.unlock()
        return files[rel]
    }
}
