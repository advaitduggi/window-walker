import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

// Turns PMD SpriteCollab animation sheets into WindowWalker sprite packs (one folder per Pokémon: walk / idle / work / cheer / sad /
// sleep / dance GIFs, all facing right) and writes pokedex.json next to them.
// Usage: pokemon-sprites [--meta-only] [--shiny-only] [--credits-only] <cacheDir> <outDir>
// Shiny: when <cacheDir>/sprite/<NNNN>/shiny/Walk-Anim.png exists (SpriteCollab's sprite/<dex>/0000/0001, fetched by fetch-pokemon.sh) every pack also gets
// a `shiny/` folder mirroring its layout (walk.gif, idle.gif, anims/, angles/). An animation the shiny set lacks is the normal one recoloured with the colour
// map learnt from the pair (normal Walk, shiny Walk). The shiny pictures are cut with the NORMAL pictures' crop, so canvas, shrink and anchors are identical
// and the app reuses the normal meta.json (a shiny/meta.json is written only if something still differs). WW_SHINY=0 skips it; --shiny-only adds just that.
// Besides the pictures every pack gets a meta.json: for each picture its canvas size, the shrink (`fit`) it was drawn with and where the buddy stands
// (the ground point and the body centre, from SpriteCollab's Shadow sheet, in pixels of the written picture), so the app can line animations up exactly.
// cacheDir holds sprite/<NNNN>/<Anim>-Anim.png + AnimData.xml and the PokeAPI csv files; outDir is ~/.window-walker/sprites/Pokémon.
// A Pokémon that already has a file or folder of that name in outDir is skipped (your own art wins).

var args = CommandLine.arguments
// --meta-only: recompute meta.json for the packs that already exist, without writing any picture (the same crop, centring and shrink the original run used).
let metaOnly = args.contains("--meta-only")
let shinyOnly = args.contains("--shiny-only")
let portraitsOnly = args.contains("--shiny-portraits-only")   // copy the shiny portraits into packs that already have a shiny folder, nothing else
let creditsOnly = args.contains("--credits-only")   // write only credits.json (who drew each Pokémon's sprites) into an existing library
let wantShiny = ProcessInfo.processInfo.environment["WW_SHINY"] != "0" && !metaOnly
var cropDir: URL? = nil   // while the shiny pass runs: the normal sheets' folder, whose alpha box every shiny picture is cut with
args.removeAll { $0.hasPrefix("--") }
guard args.count == 3 else { print("usage: pokemon-sprites [--meta-only] <cacheDir> <outDir>"); exit(2) }
let cache = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[2])

/// credits.json: Pokédex number -> the artists SpriteCollab credits for that Pokémon's sprites (primary first), from its tracker.json and credit_names.txt
/// (both fetched into the cache by fetch-pokemon.sh). The app shows them in the studio's right-click help; nothing is downloaded at run time.
func writeCredits() {
    guard let td = try? Data(contentsOf: cache.appendingPathComponent("tracker.json")), let tracker = try? JSONSerialization.jsonObject(with: td) as? [String: Any],
          let names = try? String(contentsOf: cache.appendingPathComponent("credit_names.txt"), encoding: .utf8) else { print("credits: tracker.json / credit_names.txt missing in the cache, skipped"); return }
    var who: [String: String] = [:]   // "<@!id>" (or "CHUNSOFT") -> display name
    for line in names.split(separator: "\n").dropFirst() {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        if f.count >= 2 { who[f[1]] = f[0] == "CHUNSOFT" ? "Spike Chunsoft" : f[0] }
    }
    var byDex: [String: [String]] = [:]
    for n in 1...1025 {
        guard let e = tracker[String(format: "%04d", n)] as? [String: Any], let c = e["sprite_credit"] as? [String: Any] else { continue }
        let ids = [c["primary"] as? String ?? ""] + (c["secondary"] as? [String] ?? [])
        let list = ids.filter { !$0.isEmpty }.compactMap { who[$0] ?? ($0 == "CHUNSOFT" ? "Spike Chunsoft" : nil) }
        if !list.isEmpty { byDex[String(n)] = list }
    }
    if let data = try? JSONSerialization.data(withJSONObject: byDex, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: out.appendingPathComponent("credits.json")) }
    print("credits.json: \(byDex.count) Pokémon")
}
if creditsOnly { writeCredits(); exit(0) }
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

struct AnimInfo { var w = 0, h = 0; var durations: [Int] = []; var copyOf: String?; var rush: Int?, hit: Int?, ret: Int? }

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
        case "RushFrame": if let c = current { anims[c]?.rush = Int(t) }
        case "HitFrame": if let c = current { anims[c]?.hit = Int(t) }
        case "ReturnFrame": if let c = current { anims[c]?.ret = Int(t) }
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

struct Mood {
    var frames: [CGImage]; var delays: [Double]
    var crop = CGRect.zero              // the union alpha box the frames were cut to, in sheet-frame pixels (top-left origin)
    var ground: CGPoint?                // where the buddy stands (the Shadow sheet's white centre pixel, median over frames), sheet-frame pixels
    var torso: CGPoint?                 // the body centre from the Offsets sheet (black pixel), sheet-frame pixels
    var rush: Int? = nil, hit: Int? = nil, ret: Int? = nil
}

/// The median position of the pixel of one exact colour in each frame of a marker sheet row (SpriteCollab: Shadow sheet white = ground point, Offsets sheet black = torso).
func markerPoint(_ file: URL, row: Int, frames: Int, w: Int, h: Int, rgb: (UInt8, UInt8, UInt8)) -> CGPoint? {
    guard let src = CGImageSourceCreateWithURL(file as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width >= w * frames, img.height >= (row + 1) * h else { return nil }
    let W = img.width, H = img.height
    var px = [UInt8](repeating: 0, count: W * H * 4)
    guard let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
    var xs: [Double] = [], ys: [Double] = []
    for f in 0..<frames {
        var hit: (Int, Int)?
        for y in 0..<h { for x in 0..<w {
            let i = ((row * h + y) * W + f * w + x) * 4
            if px[i + 3] == 255, px[i] == rgb.0, px[i + 1] == rgb.1, px[i + 2] == rgb.2 { hit = (x, y) }
        } }
        if let hit { xs.append(Double(hit.0) + 0.5); ys.append(Double(hit.1) + 0.5) }
    }
    guard xs.count * 2 >= frames else { return nil }   // most frames must carry the marker
    xs.sort(); ys.sort()
    return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
}

/// One mood's frames from a dir: the right-facing row of the sheet (or the only row), trimmed to one box shared by its frames.
func loadMood(_ anim: String, dir: URL, info: [String: AnimInfo], facing: Int = rightRow) -> Mood? {
    guard var a = info[anim] else { return nil }
    var sheetName = anim
    let own = a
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
    var boxFrames = frames
    if let cd = cropDir, let ns = CGImageSourceCreateWithURL(cd.appendingPathComponent("\(sheetName)-Anim.png") as CFURL, nil), let nsheet = CGImageSourceCreateImageAtIndex(ns, 0, nil),
       nsheet.width == sheet.width, nsheet.height == sheet.height {
        boxFrames = (0..<a.durations.count).compactMap { nsheet.cropping(to: CGRect(x: $0 * a.w, y: row * a.h, width: a.w, height: a.h)) }
    }
    for f in boxFrames { if let b = alphaBounds(f) { box = box.map { $0.union(b) } ?? b } }
    guard let crop = box else { return nil }
    let cropped = frames.compactMap { f in f.cropping(to: crop) }
    guard cropped.count == frames.count else { return nil }
    var mood = Mood(frames: cropped, delays: a.durations.map { max(Double($0) / ticksPerSecond, 0.04) }, crop: crop)
    mood.ground = markerPoint(dir.appendingPathComponent("\(sheetName)-Shadow.png"), row: row, frames: frames.count, w: a.w, h: a.h, rgb: (255, 255, 255))
    mood.rush = own.rush ?? a.rush; mood.hit = own.hit ?? a.hit; mood.ret = own.ret ?? a.ret   // the battle's timing points (frame numbers of this animation)
    mood.torso = markerPoint(dir.appendingPathComponent("\(sheetName)-Offsets.png"), row: row, frames: frames.count, w: a.w, h: a.h, rgb: (0, 0, 0))
    return mood
}

func sanitize(_ s: String) -> String { String(s.map { "/:\\".contains($0) ? "-" : $0 }) }

/// Where a mood's art goes on the pack's canvas: every frame has the same size, so one shrink (`fit`), one origin.
struct Placement { var W: Int, H: Int, fit: Double, ox: Double, dw: Double, dh: Double }
func placement(_ m: Mood, canvas: (w: Int, h: Int), shrinkToFit: Bool) -> Placement {
    let f = m.frames[0]
    let W = canvas.w * scale, H = canvas.h * scale
    // Every mood shares one canvas and one pixel scale, so the buddy does not change size when its mood changes. The art stands on
    // the bottom edge, centred; art bigger than the canvas (an attack lunge) is shrunk to fit.
    var fit = 1.0
    if shrinkToFit { fit = min(1, Double(canvas.w) / Double(f.width), Double(canvas.h) / Double(f.height)) }
    let dw = Double(f.width * scale) * fit, dh = Double(f.height * scale) * fit
    return Placement(W: W, H: H, fit: fit, ox: (Double(W) - dw) / 2, dw: dw, dh: dh)
}

func writeGIF(_ m: Mood, canvas: (w: Int, h: Int), to url: URL, shrinkToFit: Bool) -> Bool {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, m.frames.count, nil) else { return false }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let p = placement(m, canvas: canvas, shrinkToFit: shrinkToFit)
    for (i, f) in m.frames.enumerated() {
        guard let ctx = CGContext(data: nil, width: p.W, height: p.H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .none
        ctx.draw(f, in: CGRect(x: p.ox, y: 0, width: p.dw, height: p.dh))
        guard let img = ctx.makeImage() else { return false }
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: m.delays[i]]] as CFDictionary)
    }
    return CGImageDestinationFinalize(dest)
}

/// The pixel size of a written picture (nil if unreadable), to check a recomputed canvas against the real file.
func pictureSize(_ url: URL) -> (w: Int, h: Int)? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
    return (w, h)
}

/// What the app needs to know about one written picture (all in pixels of the picture): its canvas, the shrink it was drawn with and where
/// the buddy stands. Markers come from the Shadow sheet (ground point and body centre); without it the Offsets sheet's torso gives the body
/// centre only; without either, nothing is recorded and the app measures the picture itself (`anchorSource` "alpha").
func metaEntry(_ m: Mood, canvas: (w: Int, h: Int), shrinkToFit: Bool) -> [String: Any] {
    let p = placement(m, canvas: canvas, shrinkToFit: shrinkToFit)
    var e: [String: Any] = ["canvasW": p.W, "canvasH": p.H, "fit": p.fit, "anchorSource": "alpha"]
    if let v = m.rush, m.frames.indices.contains(v) { e["rushFrame"] = v }
    if let v = m.hit, m.frames.indices.contains(v) { e["hitFrame"] = v }
    if let v = m.ret, m.frames.indices.contains(v) { e["returnFrame"] = v }
    let k = Double(scale) * p.fit
    func x(_ px: Double) -> Double { p.ox + (px - Double(m.crop.minX)) * k }
    if let g = m.ground {
        e["groundY"] = (Double(m.crop.height) - (Double(g.y) - Double(m.crop.minY))) * k
        e["bodyX"] = x(Double(g.x)); e["anchorSource"] = "shadow"
    } else if let t = m.torso { e["bodyX"] = x(Double(t.x)); e["anchorSource"] = "offsets" }
    return e
}

try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var packs = 0, files = 0, kept = 0, missing = 0
var shinyPacks = 0, shinyFallback = 0, shinyNone = 0, shinyMetaDiffers = 0

// MARK: shiny

func rgba(_ img: CGImage) -> [UInt8]? {
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return px
}
func sheetImage(_ url: URL) -> CGImage? { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }

/// Normal colour -> shiny colour, the most frequent pairing over the two Walk sheets (same size required).
func colourMap(normal: CGImage, shiny: CGImage) -> [UInt32: UInt32]? {
    guard normal.width == shiny.width, normal.height == shiny.height, let a = rgba(normal), let b = rgba(shiny) else { return nil }
    var votes: [UInt32: [UInt32: Int]] = [:]
    for i in stride(from: 0, to: a.count, by: 4) where a[i + 3] > 0 && b[i + 3] > 0 {
        let k = UInt32(a[i]) << 24 | UInt32(a[i + 1]) << 16 | UInt32(a[i + 2]) << 8 | UInt32(a[i + 3])
        let v = UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
        votes[k, default: [:]][v, default: 0] += 1
    }
    return votes.mapValues { $0.max { $0.value < $1.value }!.key }
}

func recoloured(_ img: CGImage, map: [UInt32: UInt32], to url: URL) -> Bool {
    guard var px = rgba(img) else { return false }
    for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 0 {
        let k = UInt32(px[i]) << 24 | UInt32(px[i + 1]) << 16 | UInt32(px[i + 2]) << 8 | UInt32(px[i + 3])
        if let v = map[k] { px[i] = UInt8(v >> 24); px[i + 1] = UInt8((v >> 16) & 255); px[i + 2] = UInt8((v >> 8) & 255) }
    }
    let w = img.width, h = img.height
    guard let ctx = px.withUnsafeMutableBytes({ CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) }),
          let out = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(dest, out, nil)
    return CGImageDestinationFinalize(dest)
}

/// Builds `shiny-eff/` next to the sheets: for each animation the shiny sheet when it exists (same size as the normal one), else the normal sheet recoloured,
/// plus the marker sheets (the shiny ones if present, else the normal ones). Returns nil when the Pokémon has no shiny Walk, and whether any was recoloured.
func shinySheets(in dir: URL, animInfo: [String: AnimInfo]) -> (eff: URL, fallback: Bool)? {
    let fm = FileManager.default
    let sdir = dir.appendingPathComponent("shiny"), eff = dir.appendingPathComponent("shiny-eff")
    guard fm.fileExists(atPath: sdir.appendingPathComponent("Walk-Anim.png").path), let nw = sheetImage(dir.appendingPathComponent("Walk-Anim.png")),
          let sw = sheetImage(sdir.appendingPathComponent("Walk-Anim.png")) else { return nil }
    try? fm.createDirectory(at: eff, withIntermediateDirectories: true)
    var map: [UInt32: UInt32]??   // learnt on first need
    var fallback = false
    let sheets = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix("-Anim.png") }
    for s in sheets {
        let target = eff.appendingPathComponent(s)
        if !fm.fileExists(atPath: target.path) {
            let shinyFile = sdir.appendingPathComponent(s), normalFile = dir.appendingPathComponent(s)
            if let a = sheetImage(shinyFile), let n = sheetImage(normalFile), a.width == n.width, a.height == n.height { try? fm.copyItem(at: shinyFile, to: target) }
            else if let n = sheetImage(normalFile) {
                if map == nil { map = .some(colourMap(normal: nw, shiny: sw)) }
                guard let m = map!, recoloured(n, map: m, to: target) else { continue }
                fallback = true
            }
        } else if (try? Data(contentsOf: target)) != nil, !fm.fileExists(atPath: sdir.appendingPathComponent(s).path) { fallback = true }
        for k in ["Shadow", "Offsets"] {
            let m = s.replacingOccurrences(of: "-Anim.png", with: "-\(k).png"), dst = eff.appendingPathComponent(m)
            if fm.fileExists(atPath: dst.path) { continue }
            let own = sdir.appendingPathComponent(m), normal = dir.appendingPathComponent(m)
            if fm.fileExists(atPath: own.path) { try? fm.copyItem(at: own, to: dst) } else if fm.fileExists(atPath: normal.path) { try? fm.copyItem(at: normal, to: dst) }
        }
    }
    return (eff, fallback)
}
var dex: [[String: Any]] = []
var counts: [String: Int] = [:]

for id in 1...1100 {
    guard let name = names[id] else { continue }
    var dir = cache.appendingPathComponent("sprite/" + String(format: "%04d", id))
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
    let packCanvasMoods = ["walk", "idle", "sleep", "sad"]   // the poses that stay on the ground size the canvas; the ones that leap or lunge are shrunk to fit it
    var meta: [String: Any] = [:]   // picture (path inside the pack) -> its metadata, merged into the pack's meta.json
    /// Writes a picture unless it is there already (existing files win), then records what the app needs to know about the one on disk.
    /// `--meta-only` writes nothing. A file whose size is not the recomputed canvas came from another rule: nothing is recorded for it.
    @discardableResult
    func emit(_ rel: String, _ mood: Mood, canvas: (w: Int, h: Int), shrink: Bool, in folder: URL, count: String? = nil) -> Bool {
        let dest = folder.appendingPathComponent(rel)
        var wrote = false
        if !fm.fileExists(atPath: dest.path) {
            guard !metaOnly else { return false }
            try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard writeGIF(mood, canvas: canvas, to: dest, shrinkToFit: shrink) else { return false }
            wrote = true
            if let c = count { counts[c, default: 0] += 1 }
        }
        let want = placement(mood, canvas: canvas, shrinkToFit: shrink)
        guard let have = pictureSize(dest), have.w == want.W, have.h == want.H else { print("  \(name)/\(rel): canvas differs from the file (skipped)"); counts["mismatch", default: 0] += 1; return wrote }
        meta[rel] = metaEntry(mood, canvas: canvas, shrinkToFit: shrink)
        counts["meta", default: 0] += 1
        return wrote
    }
    func writeMeta(_ folder: URL) {
        guard !meta.isEmpty else { return }
        let url = folder.appendingPathComponent("meta.json")
        var files = ((try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["files"] as? [String: Any] ?? [:]
        for (k, v) in meta { files[k] = v }
        // The direction every animation starts in (the app's `defaultRow`): the right-hand 3/4 view (row 1; moods only drawn as row 7 use it mirrored) when the pack has angled art, else the right side view (row 2).
        let angled = fm.fileExists(atPath: folder.appendingPathComponent("angles/walk-1.gif").path)
        let doc: [String: Any] = ["version": 1, "scale": scale, "defaultRow": angled ? 1 : 2, "files": files]
        if let data = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: url) }
    }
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
    /// The shiny portrait (`shiny/portrait.png`) and the shiny emotion portraits (`shiny/portraits/<emotion>.png`) from SpriteCollab's 0000/0001 portrait folder; a
    /// missing one simply stays absent and the app shows the normal portrait.
    func addShinyPortraits(_ folder: URL) {
        let sfolder = folder.appendingPathComponent("shiny")
        guard fm.fileExists(atPath: sfolder.path) else { return }
        let n = String(format: "%04d", id)
        let main = cache.appendingPathComponent("portrait/\(n)-shiny.png"), dest = sfolder.appendingPathComponent("portrait.png")
        if fm.fileExists(atPath: main.path), !fm.fileExists(atPath: dest.path), (try? fm.copyItem(at: main, to: dest)) != nil { counts["shinyPortrait", default: 0] += 1 }
        let pdir = sfolder.appendingPathComponent("portraits")
        for e in ["Happy", "Joyous", "Sad", "Pain", "Angry", "Worried", "Surprised", "Determined", "Sigh", "Dizzy", "Stunned", "Crying"] {
            let src = cache.appendingPathComponent("portrait/\(n)-shiny-\(e).png"), d = pdir.appendingPathComponent(e.lowercased() + ".png")
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: d.path) else { continue }
            try? fm.createDirectory(at: pdir, withIntermediateDirectories: true)
            if (try? fm.copyItem(at: src, to: d)) != nil { counts["shinyEmotion", default: 0] += 1 }
        }
    }
    /// Every other animation the Pokémon has (`anims/<Name>.gif`: Attack, Strike, Shoot, Emit, Swing, Double, Rotate, Appeal, ...), right-facing,
    /// for the settings preview's animation chips and for variety at stops.
    func addExtras(_ folder: URL, canvas: (w: Int, h: Int)) {
        for name in animInfo.keys.sorted() where !["Walk", "Idle", "Sleep", "Hurt", "Pain", "Dance"].contains(name) {
            let rel = "anims/" + name + ".gif"
            if metaOnly && !fm.fileExists(atPath: folder.appendingPathComponent(rel).path) { continue }
            guard let m = loadMood(name, dir: dir, info: animInfo) else { continue }
            emit(rel, m, canvas: canvas, shrink: true, in: folder, count: "extra")
        }
    }
    /// Angled art for the settings preview and its rotate buttons, in `angles/<mood>-<row>.gif` (row 0 down, 1 down-right, 2 right, 3 up-right,
    /// 4 up, 5 up-left, 6 left, 7 down-left = the 3/4 view looking at you). Walk and idle get all eight directions, the other moods the 3/4 view.
    func addAngles(_ folder: URL, canvas: (w: Int, h: Int)) {
        for c in chosen {
            let all = c.file == "walk" || c.file == "idle"
            for row in (all ? Array(0...7) : [7]) {
                let rel = "angles/\(c.file)-\(row).gif"
                if metaOnly && !fm.fileExists(atPath: folder.appendingPathComponent(rel).path) { continue }
                guard let m = loadMood(c.anim, dir: dir, info: animInfo, facing: row) else { continue }
                emit(rel, m, canvas: canvas, shrink: !packCanvasMoods.contains(c.file), in: folder, count: "angle")
            }
        }
    }
    func canvasFor() -> (w: Int, h: Int) {
        var cw = walk.mood.frames[0].width, ch = walk.mood.frames[0].height
        for c in chosen where packCanvasMoods.contains(c.file) { cw = max(cw, c.mood.frames[0].width); ch = max(ch, c.mood.frames[0].height) }
        return (cw, ch)
    }
    /// The shiny mirror of a finished pack: `<pack>/shiny/` with the same layout. Existing files are kept; nothing for a Pokémon with no shiny Walk.
    func doShiny() {
        guard wantShiny else { return }
        let normalDir = dir
        guard let sheets = shinySheets(in: normalDir, animInfo: animInfo) else { shinyNone += 1; return }
        let sfolder = folder.appendingPathComponent("shiny")
        // The normal pack's facts, to compare against: the shiny pictures use the normal crop, so they should match exactly.
        let normalMeta = (((try? Data(contentsOf: folder.appendingPathComponent("meta.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["files"] as? [String: [String: Any]]) ?? [:]
        let saved = (meta, dir); meta = [:]
        dir = sheets.eff; cropDir = normalDir
        defer { dir = saved.1; cropDir = nil; meta = saved.0 }
        // `chosen` holds the NORMAL moods; the shiny pictures come from the shiny sheets (`dir` is now the shiny set), cut with the normal crop.
        let normalChosen = chosen
        chosen = []
        for m in moods { for a in m.anims { if let mood = loadMood(a, dir: dir, info: animInfo) { chosen.append((m.file, mood, a)); break } } }
        defer { chosen = normalChosen }
        let canvas = canvasFor()
        try? fm.createDirectory(at: sfolder, withIntermediateDirectories: true)
        for c in chosen { emit(c.file + ".gif", c.mood, canvas: canvas, shrink: !packCanvasMoods.contains(c.file), in: sfolder) }
        addAngles(sfolder, canvas: canvas)
        addExtras(sfolder, canvas: canvas)
        addShinyPortraits(folder)
        shinyPacks += 1
        if sheets.fallback { shinyFallback += 1 }
        func same(_ a: Any?, _ b: Any?) -> Bool { guard let x = (a as? NSNumber)?.doubleValue, let y = (b as? NSNumber)?.doubleValue else { return a == nil && b == nil }; return abs(x - y) < 0.01 }
        var differs = false
        for (rel, e) in meta {
            guard let n = normalMeta[rel], let e = e as? [String: Any] else { continue }
            for k in ["canvasW", "canvasH", "fit", "groundY", "bodyX"] where !same(n[k], e[k]) { differs = true; print("  \(name)/shiny/\(rel): \(k) differs from the normal picture") }
        }
        if differs { shinyMetaDiffers += 1; writeMeta(sfolder) }
    }
    let portrait = cache.appendingPathComponent("portrait/\(String(format: "%04d", id)).png")
    if portraitsOnly { addShinyPortraits(folder); continue }
    if shinyOnly {   // only add shiny to the packs that exist
        if fm.fileExists(atPath: folder.appendingPathComponent("walk.gif").path) { doShiny() }
        continue
    }
    if fm.fileExists(atPath: folder.path) {   // a pack from an earlier run: add what is missing (its portrait, newer moods), touch nothing else, and (re)write its metadata
        if !metaOnly {
            let dest = folder.appendingPathComponent("portrait.png")
            if fm.fileExists(atPath: portrait.path), !fm.fileExists(atPath: dest.path) { try? fm.copyItem(at: portrait, to: dest) }
        }
        let canvas = canvasFor()
        if fm.fileExists(atPath: folder.appendingPathComponent("walk.gif").path) {
            for c in chosen { if emit(c.file + ".gif", c.mood, canvas: canvas, shrink: !packCanvasMoods.contains(c.file), in: folder, count: c.file) { files += 1 } }
        }
        addAngles(folder, canvas: canvas)
        if !metaOnly { addEmotions(folder) }
        addExtras(folder, canvas: canvas)
        writeMeta(folder)
        doShiny()
        kept += 1; continue
    }
    if metaOnly { continue }
    if fm.fileExists(atPath: folder.appendingPathExtension("gif").path) { kept += 1; continue }

    // One canvas for the pack, sized by the poses that stay on the ground (walk, idle, sleep, sad). The ones that leap or lunge (attack,
    // hop, dance) are shrunk to fit, so a jump does not make the everyday walking buddy small.
    let canvas = canvasFor()
    try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
    var ok = 0
    for c in chosen {
        if emit(c.file + ".gif", c.mood, canvas: canvas, shrink: !packCanvasMoods.contains(c.file), in: folder, count: c.file) { ok += 1 }
    }
    if fm.fileExists(atPath: portrait.path) { try? fm.copyItem(at: portrait, to: folder.appendingPathComponent("portrait.png")) }
    if ok > 0 { addAngles(folder, canvas: canvas); addEmotions(folder); addExtras(folder, canvas: canvas); writeMeta(folder); doShiny() }
    if ok > 0 { packs += 1; files += ok } else { try? fm.removeItem(at: folder) }
}

if !metaOnly, !shinyOnly, !portraitsOnly, let data = try? JSONSerialization.data(withJSONObject: dex, options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: out.appendingPathComponent("pokedex.json"))
}
if !metaOnly, !shinyOnly, !portraitsOnly { writeCredits() }
print("packs written: \(packs) (\(files) pictures), kept existing: \(kept), no walk sheet: \(missing), pokedex entries: \(dex.count)")
print("extra animations: \(counts["extra"] ?? 0)")
print("metadata entries: \(counts["meta"] ?? 0), canvas mismatches skipped: \(counts["mismatch"] ?? 0)")
print("emotion portraits: \(counts["emotion"] ?? 0)")
print("shiny portraits: \(counts["shinyPortrait"] ?? 0), shiny emotion portraits: \(counts["shinyEmotion"] ?? 0)")
print("angled pictures: \(counts["angle"] ?? 0)")
print("shiny packs written: \(shinyPacks) (with recoloured animations: \(shinyFallback), meta.json written because anchors differ: \(shinyMetaDiffers)), without shiny: \(shinyNone)")
print("per mood: " + moods.map { "\($0.file)=\(counts[$0.file] ?? 0)" }.joined(separator: " "))
