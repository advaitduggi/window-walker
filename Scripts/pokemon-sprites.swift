import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

// Turns PMD SpriteCollab animation sheets into WindowWalker sprite packs (one folder per Pokémon: walk / idle / work / cheer / sad /
// sleep / dance GIFs, all facing right) and writes pokedex.json next to them.
// Usage: pokemon-sprites <cacheDir> <outDir>
// cacheDir holds sprite/<NNNN>/<Anim>-Anim.png + AnimData.xml and the PokeAPI csv files; outDir is ~/.window-walker/sprites/Pokémon.
// A Pokémon that already has a file or folder of that name in outDir is skipped (your own art wins).

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: pokemon-sprites <cacheDir> <outDir>"); exit(2) }
let cache = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[2])
let scale = 4            // integer nearest-neighbour upscale, so the pixel art stays crisp at any size
let rightRow = 2         // SpriteCollab rows: down, down-right, RIGHT, up-right, up, up-left, left, down-left
let ticksPerSecond = 60.0

/// The pack files and which SpriteCollab animation feeds each (first one the Pokémon has wins).
let moods: [(file: String, anims: [String])] = [
    ("walk", ["Walk"]),
    ("idle", ["Idle"]),
    ("work", ["Charge", "Attack"]),
    ("cheer", ["Hop", "Dance", "Twirl"]),
    ("sad", ["Hurt", "Pain"]),
    ("pain", ["Pain"]),
    ("sleep", ["Sleep"]),
    ("dance", ["Dance", "Twirl", "Hop"]),
]

// MARK: csv

func csv(_ name: String) -> [[String]] {
    guard let text = try? String(contentsOf: cache.appendingPathComponent(name + ".csv"), encoding: .utf8) else { return [] }
    return text.split(separator: "\n", omittingEmptySubsequences: true).dropFirst().map { line in
        var fields: [String] = [], cur = "", quoted = false
        for ch in line {
            if ch == "\"" { quoted.toggle() } else if ch == "," && !quoted { fields.append(cur); cur = "" } else { cur.append(ch) }
        }
        fields.append(cur)
        return fields
    }
}
var names: [Int: String] = [:], genus: [Int: String] = [:]
for r in csv("pokemon_species_names") where r.count >= 4 && r[1] == "9" {
    if let id = Int(r[0]) { names[id] = r[2]; genus[id] = r[3] }
}
var typeName: [Int: String] = [:]
for r in csv("types") where r.count >= 2 { if let id = Int(r[0]) { typeName[id] = r[1] } }
var types: [Int: [(slot: Int, name: String)]] = [:]
for r in csv("pokemon_types") where r.count >= 3 {
    if let id = Int(r[0]), let t = Int(r[1]), let slot = Int(r[2]), let n = typeName[t] { types[id, default: []].append((slot, n)) }
}
var generation: [Int: Int] = [:]
for r in csv("pokemon_species") where r.count >= 3 { if let id = Int(r[0]), let g = Int(r[2]) { generation[id] = g } }

// MARK: AnimData.xml (every animation's frame size, per-frame durations, or the animation it copies)

struct AnimInfo { var w = 0, h = 0; var durations: [Int] = []; var copyOf: String? }

final class AnimParser: NSObject, XMLParserDelegate {
    var anims: [String: AnimInfo] = [:]
    private var current: String?, text = ""
    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if e == "Anim" { current = nil }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch e {
        case "Name": current = t; if anims[t] == nil { anims[t] = AnimInfo() }
        case "FrameWidth": if let c = current { anims[c]?.w = Int(t) ?? 0 }
        case "FrameHeight": if let c = current { anims[c]?.h = Int(t) ?? 0 }
        case "Duration": if let c = current { anims[c]?.durations.append(Int(t) ?? 8) }
        case "CopyOf": if let c = current, !t.isEmpty { anims[c]?.copyOf = t }
        default: break
        }
    }
}

// MARK: pixels

func alphaBounds(_ img: CGImage) -> CGRect? {   // top-left origin: a bitmap context's memory rows run from the top, like CGImage.cropping
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    var minX = w, minY = h, maxX = -1, maxY = -1
    for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
    return maxX < 0 ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
}

struct Mood { var frames: [CGImage]; var delays: [Double] }

/// One mood's frames from a dir: the right-facing row of the sheet (or the only row), trimmed to one box shared by its frames.
func loadMood(_ anim: String, dir: URL, info: [String: AnimInfo], facing: Int = rightRow) -> Mood? {
    guard var a = info[anim] else { return nil }
    var sheetName = anim
    if let c = a.copyOf, let src = info[c] { a = src; sheetName = c }
    guard a.w > 0, a.h > 0, !a.durations.isEmpty,
          let src = CGImageSourceCreateWithURL(dir.appendingPathComponent("\(sheetName)-Anim.png") as CFURL, nil),
          let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil),
          sheet.width >= a.w * a.durations.count else { return nil }
    let rows = max(sheet.height / a.h, 1)
    guard rows >= 8 || facing == rightRow else { return nil }   // a one-row sheet has no other directions
    let row = rows >= 3 ? facing : 0
    var frames: [CGImage] = []
    for i in 0..<a.durations.count {
        if let f = sheet.cropping(to: CGRect(x: i * a.w, y: row * a.h, width: a.w, height: a.h)) { frames.append(f) }
    }
    guard frames.count == a.durations.count else { return nil }
    var box: CGRect?
    for f in frames { if let b = alphaBounds(f) { box = box.map { $0.union(b) } ?? b } }
    guard let crop = box else { return nil }
    let cropped = frames.compactMap { f in f.cropping(to: crop) }
    guard cropped.count == frames.count else { return nil }
    return Mood(frames: cropped, delays: a.durations.map { max(Double($0) / ticksPerSecond, 0.04) })
}

func sanitize(_ s: String) -> String { String(s.map { "/:\\".contains($0) ? "-" : $0 }) }

func writeGIF(_ m: Mood, canvas: (w: Int, h: Int), to url: URL, shrinkToFit: Bool) -> Bool {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, m.frames.count, nil) else { return false }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let W = canvas.w * scale, H = canvas.h * scale
    for (i, f) in m.frames.enumerated() {
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .none
        // Every mood shares one canvas and one pixel scale, so the buddy does not change size when its mood changes. The art stands on
        // the bottom edge, centred; art bigger than the canvas (an attack lunge) is shrunk to fit.
        var fit = 1.0
        if shrinkToFit { fit = min(1, Double(canvas.w) / Double(f.width), Double(canvas.h) / Double(f.height)) }
        let dw = Double(f.width * scale) * fit, dh = Double(f.height * scale) * fit
        ctx.draw(f, in: CGRect(x: (Double(W) - dw) / 2, y: 0, width: dw, height: dh))
        guard let img = ctx.makeImage() else { return false }
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: m.delays[i]]] as CFDictionary)
    }
    return CGImageDestinationFinalize(dest)
}

try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var packs = 0, files = 0, kept = 0, missing = 0
var dex: [[String: Any]] = []
var counts: [String: Int] = [:]

for id in 1...1100 {
    guard let name = names[id] else { continue }
    let dir = cache.appendingPathComponent("sprite/" + String(format: "%04d", id))
    let folder = out.appendingPathComponent(sanitize(name))
    var entry: [String: Any] = ["id": id, "name": name, "genus": genus[id] ?? "", "types": (types[id] ?? []).sorted { $0.slot < $1.slot }.map(\.name)]
    if let g = generation[id] { entry["generation"] = g }

    var chosen: [(file: String, mood: Mood, anim: String)] = []
    var animInfo: [String: AnimInfo] = [:]
    if let xmlData = try? Data(contentsOf: dir.appendingPathComponent("AnimData.xml")) {
        let parser = AnimParser(), xml = XMLParser(data: xmlData)
        xml.delegate = parser
        xml.parse()
        animInfo = parser.anims
        for m in moods {
            for a in m.anims { if let mood = loadMood(a, dir: dir, info: parser.anims) { chosen.append((m.file, mood, a)); break } }
        }
    }
    guard let walk = chosen.first(where: { $0.file == "walk" }) else { missing += 1; entry["sprite"] = false; dex.append(entry); continue }
    entry["sprite"] = true
    entry["moods"] = chosen.map(\.file)
    dex.append(entry)

    let fm = FileManager.default
    /// Emotion portraits for the hero tile (`portraits/<emotion>.png`): the buddy's face follows what it is going through.
    func addEmotions(_ folder: URL) {
        let pdir = folder.appendingPathComponent("portraits")
        for e in ["Happy", "Joyous", "Sad", "Pain", "Angry", "Worried", "Surprised", "Determined", "Sigh", "Dizzy", "Stunned", "Crying"] {
            let src = cache.appendingPathComponent("portrait/\(String(format: "%04d", id))-\(e).png")
            let dest = pdir.appendingPathComponent(e.lowercased() + ".png")
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dest.path) else { continue }
            try? fm.createDirectory(at: pdir, withIntermediateDirectories: true)
            if (try? fm.copyItem(at: src, to: dest)) != nil { counts["emotion", default: 0] += 1 }
        }
    }
    /// Every other animation the Pokémon has (`anims/<Name>.gif`: Attack, Strike, Shoot, Emit, Swing, Double, Rotate, Appeal, ...), right-facing,
    /// for the settings preview's animation chips and for variety at stops.
    func addExtras(_ folder: URL, canvas: (w: Int, h: Int)) {
        let adir = folder.appendingPathComponent("anims")
        for name in animInfo.keys.sorted() where !["Walk", "Idle", "Sleep", "Hurt", "Pain", "Dance"].contains(name) {
            let dest = adir.appendingPathComponent(name + ".gif")
            if fm.fileExists(atPath: dest.path) { continue }
            guard let m = loadMood(name, dir: dir, info: animInfo) else { continue }
            try? fm.createDirectory(at: adir, withIntermediateDirectories: true)
            if writeGIF(m, canvas: canvas, to: dest, shrinkToFit: true) { counts["extra", default: 0] += 1 }
        }
    }
    /// Angled art for the settings preview and its rotate buttons, in `angles/<mood>-<row>.gif` (row 0 down, 1 down-right, 2 right, 3 up-right,
    /// 4 up, 5 up-left, 6 left, 7 down-left = the 3/4 view looking at you). Walk and idle get all eight directions, the other moods the 3/4 view.
    func addAngles(_ folder: URL, canvas: (w: Int, h: Int)) {
        let adir = folder.appendingPathComponent("angles")
        for c in chosen {
            let all = c.file == "walk" || c.file == "idle"
            for row in (all ? Array(0...7) : [7]) {
                let dest = adir.appendingPathComponent("\(c.file)-\(row).gif")
                if fm.fileExists(atPath: dest.path) { continue }
                guard let m = loadMood(c.anim, dir: dir, info: animInfo, facing: row) else { continue }
                try? fm.createDirectory(at: adir, withIntermediateDirectories: true)
                if writeGIF(m, canvas: canvas, to: dest, shrinkToFit: !["walk", "idle", "sleep", "sad"].contains(c.file)) { counts["angle", default: 0] += 1 }
            }
        }
    }
    let portrait = cache.appendingPathComponent("portrait/\(String(format: "%04d", id)).png")
    if fm.fileExists(atPath: folder.path) {   // a pack from an earlier run: add what is missing (its portrait, newer moods), touch nothing else
        let dest = folder.appendingPathComponent("portrait.png")
        if fm.fileExists(atPath: portrait.path), !fm.fileExists(atPath: dest.path) { try? fm.copyItem(at: portrait, to: dest) }
        if fm.fileExists(atPath: folder.appendingPathComponent("walk.gif").path) {
            var cw = walk.mood.frames[0].width, ch = walk.mood.frames[0].height   // the same canvas rule as for a new pack
            for c in chosen where ["walk", "idle", "sleep", "sad"].contains(c.file) { cw = max(cw, c.mood.frames[0].width); ch = max(ch, c.mood.frames[0].height) }
            for c in chosen where !fm.fileExists(atPath: folder.appendingPathComponent(c.file + ".gif").path) {
                if writeGIF(c.mood, canvas: (cw, ch), to: folder.appendingPathComponent(c.file + ".gif"), shrinkToFit: !["walk", "idle", "sleep", "sad"].contains(c.file)) { counts[c.file, default: 0] += 1; files += 1 }
            }
        }
        var cw2 = walk.mood.frames[0].width, ch2 = walk.mood.frames[0].height
        for c in chosen where ["walk", "idle", "sleep", "sad"].contains(c.file) { cw2 = max(cw2, c.mood.frames[0].width); ch2 = max(ch2, c.mood.frames[0].height) }
        addAngles(folder, canvas: (cw2, ch2))
        addEmotions(folder)
        addExtras(folder, canvas: (cw2, ch2))
        kept += 1; continue
    }
    if fm.fileExists(atPath: folder.appendingPathExtension("gif").path) { kept += 1; continue }

    // One canvas for the pack, sized by the poses that stay on the ground (walk, idle, sleep, sad). The ones that leap or lunge (attack,
    // hop, dance) are shrunk to fit, so a jump does not make the everyday walking buddy small.
    var cw = walk.mood.frames[0].width, ch = walk.mood.frames[0].height
    for c in chosen where ["walk", "idle", "sleep", "sad"].contains(c.file) { cw = max(cw, c.mood.frames[0].width); ch = max(ch, c.mood.frames[0].height) }
    try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
    var ok = 0
    for c in chosen {
        if writeGIF(c.mood, canvas: (cw, ch), to: folder.appendingPathComponent(c.file + ".gif"), shrinkToFit: !["walk", "idle", "sleep", "sad"].contains(c.file)) { ok += 1; counts[c.file, default: 0] += 1 }
    }
    if fm.fileExists(atPath: portrait.path) { try? fm.copyItem(at: portrait, to: folder.appendingPathComponent("portrait.png")) }
    if ok > 0 { addAngles(folder, canvas: (cw, ch)); addEmotions(folder); addExtras(folder, canvas: (cw, ch)) }
    if ok > 0 { packs += 1; files += ok } else { try? fm.removeItem(at: folder) }
}

if let data = try? JSONSerialization.data(withJSONObject: dex, options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: out.appendingPathComponent("pokedex.json"))
}
print("packs written: \(packs) (\(files) pictures), kept existing: \(kept), no walk sheet: \(missing), pokedex entries: \(dex.count)")
print("extra animations: \(counts["extra"] ?? 0)")
print("emotion portraits: \(counts["emotion"] ?? 0)")
print("angled pictures: \(counts["angle"] ?? 0)")
print("per mood: " + moods.map { "\($0.file)=\(counts[$0.file] ?? 0)" }.joined(separator: " "))
