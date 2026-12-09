import CoreGraphics
import Foundation

/// Pixel-art speech bubbles, stored as character grids and turned into tiny images once (no image files).
/// `#` outline, `.` fill, `r` red, `b` blue, `p` pink, `h` light pink, `o` Claude orange, `g` green, `s` sand, space transparent. Show them with nearest-neighbour magnification.
/// A bubble drawn as two same-size images: the `frame` (outline, fill and tail), which mirrors with the sprite so the tail
/// swaps sides, and the `glyph` inside it (text / emoji / notes), which is kept facing forward.
struct BubbleArt {
    let frame: CGImage
    let glyph: CGImage
    /// What the bubble means, for the optional sounds (`chirpTable`); nil = silent.
    var tag: String? = nil
}

extension Optional where Wrapped == BubbleArt {
    func tagged(_ t: String) -> BubbleArt? { guard var a = self else { return nil }; a.tag = t; return a }
}

enum Bubble {
    /// Exclamation bubble, 16x16 px.
    static let exclaim = [
        "  ############  ",
        " #............# ",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#..............#",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#..............#",
        " #............# ",
        "  #####..#####  ",
        "      #.#       ",
        "      ##        ",
    ]

    /// "…" bubble (three dots), 16x16 px.
    static let dots = [
        "  ############  ",
        " #............# ",
        "#..............#",
        "#..............#",
        "#..............#",
        "#..............#",
        "#...##.##.##...#",
        "#...##.##.##...#",
        "#..............#",
        "#..............#",
        "#..............#",
        "#..............#",
        " #............# ",
        "  #####..#####  ",
        "      #.#       ",
        "      ##        ",
    ]

    /// "?" bubble (blue), 16x16 px.
    static let question = [
        "  ############  ",
        " #............# ",
        "#.....bbbb.....#",
        "#....bb..bb....#",
        "#........bb....#",
        "#.......bb.....#",
        "#......bb......#",
        "#......bb......#",
        "#..............#",
        "#......bb......#",
        "#......bb......#",
        "#..............#",
        " #............# ",
        "  #####..#####  ",
        "      #.#       ",
        "      ##        ",
    ]

    /// The shared outline: `interior` is the ten rows between the rounded top and the tail.
    static func bubble(_ interior: [String]) -> [String] {
        ["  ############  ", " #............# "] + interior + [" #............# ", "  #####..#####  ", "      #.#       ", "      ##        "]
    }

    /// Pixel heart bubble (pink; "p" body, "h" highlight), 16x16 px. Drawn to match the sheet's heart frames.
    static let heart = bubble([
        "#..............#",
        "#...ppp..ppp...#",
        "#..hppppppppp..#",
        "#..pppppppppp..#",
        "#..pppppppppp..#",
        "#...pppppppp...#",
        "#....pppppp....#",
        "#.....pppp.....#",
        "#......pp......#",
        "#..............#",
    ])

    /// Single eighth-note bubble, 16x16 px (hand drawn in the same style; not on the sheet).
    static let noteSingle = bubble([
        "#..............#",
        "#..............#",
        "#......####....#",
        "#......#..##...#",
        "#......#...#...#",
        "#......#.......#",
        "#......#.......#",
        "#....###.......#",
        "#....###.......#",
        "#..............#",
    ])

    /// Beamed double-note bubble, 16x16 px (hand drawn).
    static let noteDouble = bubble([
        "#..............#",
        "#..............#",
        "#....#######...#",
        "#....#.....#...#",
        "#....#.....#...#",
        "#....#.....#...#",
        "#....#.....#...#",
        "#..###...###...#",
        "#..###...###...#",
        "#..............#",
    ])

    /// Builds a bubble from parts placed on its 14x10 interior (`.` in a part is transparent).
    static func scene(_ parts: [(art: [String], x: Int, y: Int)]) -> [String] {
        var rows = Array(repeating: Array(repeating: Character("."), count: 14), count: 10)
        for p in parts { for (j, line) in p.art.enumerated() { for (i, ch) in line.enumerated() where ch != "." { rows[p.y + j][p.x + i] = ch } } }
        return bubble(rows.map { "#" + String($0) + "#" })
    }

    // Claude's spark (the starburst), in Claude orange ("o"). Two frames that alternate while Claude works, like a pulse.
    private static let sparkBig = [
        "....oo....", ".o..oo..o.", "..o.oo.o..", "...oooo...", "oooooooooo",
        "oooooooooo", "...oooo...", "..o.oo.o..", ".o..oo..o.", "....oo....",
    ]
    private static let sparkSmall = [
        "..........", "..........", "....oo....", "....oo....", "..oooooo..",
        "..oooooo..", "....oo....", "....oo....", "..........", "..........",
    ]
    static let sparkTiny = ["...o...", "o..o..o", ".o.o.o.", "ooooooo", ".o.o.o.", "o..o..o", "...o..."]

    static let claudeWorkA = scene([(sparkBig, 2, 0)])
    static let claudeWorkB = scene([(sparkSmall, 2, 0)])
    /// Claude is waiting for you: the spark and a "?".
    static let claudeAsk = scene([(sparkTiny, 1, 1), ([".##", "#.#", "..#", ".#.", ".#.", "...", ".#."], 10, 1)])
    /// Claude is done: the spark and a green check.
    static let claudeDone = scene([(sparkTiny, 1, 1), (["....g", "...g.", "g.g..", ".g..."], 9, 3)])

    /// Splits a bubble grid into its frame and its glyph (everything inside the ten interior rows that is not plain fill).
    static func art(_ rows: [String]) -> BubbleArt? {
        var frame = rows.map { Array($0) }, glyph = rows.map { Array(repeating: Character(" "), count: $0.count) }
        for y in 2...11 { for x in 1...14 where frame[y][x] != "." { glyph[y][x] = frame[y][x]; frame[y][x] = "." } }
        guard let f = image(frame.map { String($0) }), let g = image(glyph.map { String($0) }) else { return nil }
        return BubbleArt(frame: f, glyph: g)
    }

    // Focus timer: an hourglass in ink ("#") with amber sand ("s"); two frames alternate so the sand seems to fall.
    private static let hourglassA = ["#######", ".#sss#.", "..#s#..", "...s...", "..#.#..", ".#...#.", ".#.s.#.", "#######"]
    private static let hourglassB = ["#######", ".#...#.", "..#.#..", "...s...", "..#s#..", ".#sss#.", ".#sss#.", "#######"]
    static let focusA = scene([(hourglassA, 3, 1)])
    static let focusB = scene([(hourglassB, 3, 1)])

    /// Adds a one-pixel ink outline around the opaque pixels of a small picture (so yellow reads on the white bubble).
    private static func outlined(_ art: [String]) -> [String] {
        let h = art.count, w = art.map(\.count).max() ?? 0
        var g = Array(repeating: Array(repeating: Character("."), count: w + 2), count: h + 2)
        for (j, row) in art.enumerated() { for (i, ch) in row.enumerated() { g[j + 1][i + 1] = ch } }
        var out = g
        for j in 0..<(h + 2) { for i in 0..<(w + 2) where g[j][i] == "." {
            for dj in -1...1 { for di in -1...1 where (0..<(h + 2)).contains(j + dj) && (0..<(w + 2)).contains(i + di) {
                let n = g[j + dj][i + di]; if n != "." && n != "#" { out[j][i] = "#" }
            } }
        } }
        return out.map { String($0) }
    }

    // Battery: a lightning bolt when a charger is plugged in; a frown when the battery is low and it is unplugged.
    private static let bolt = outlined(["...yyy", "..yyy.", ".yyy..", "yyyyyy", "..yyy.", "..yy..", ".yy...", ".y...."])
    private static let frown = outlined([".yyyyy.", "yy#y#yy", "yy#y#yy", "yyyyyyy", "yy###yy", "y#yyy#y", ".yyyyy."])
    private static let star = outlined(["...y...", "...y...", "yyyyyyy", ".yyyyy.", "..yyy..", ".yy.yy.", ".y...y."])
    /// The lucky shiny's "Shiny!" bubble: a yellow star.
    static let shinyArt = art(scene([(star, 3, 1)])).tagged("shiny")
    static let boltArt = art(scene([(bolt, 3, 0)]))
    static let frownArt = art(scene([(frown, 2, 0)])).tagged("frown")

    // Build buddy: one 7x7 badge per tool (white letter cut out of a coloured square) plus a hammer, check or cross.
    private static func badge(_ c: Character, holes: [String]) -> [String] {   // holes: the 5x5 letter, "1" = white
        let line = { (r: String) in String(c) + r.map { $0 == "1" ? "." : String(c) }.joined() + String(c) }
        let edge = String(repeating: c, count: 7)
        return [edge] + holes.map(line) + [edge]
    }
    private static let hammerBadge = [".kkkkk.", "kkkkkkk", ".kkkkk.", "...k...", "...k...", "...k...", "...k..."]
    private static let hammerUp = [".###.", ".###.", "..#..", "..#..", "..#.."]
    private static let hammerDown = [".....", "..#..", "..#..", ".###.", ".###."]
    private static let tick = ["....g", "...g.", "g.g..", ".g..."]
    private static let cross = ["r...r", ".r.r.", "..r..", ".r.r.", "r...r"]

    static func toolBadge(_ tool: BuildTool) -> [String] {
        switch tool {
        case .xcode: return badge("b", holes: ["10001", "01010", "00100", "01010", "10001"])   // X
        case .swift: return badge("o", holes: ["11111", "10000", "11111", "00001", "11111"])   // S
        case .npm:   return badge("r", holes: ["11111", "10001", "10001", "10001", "10001"])   // n
        case .cargo: return badge("n", holes: ["11111", "10000", "10000", "10000", "11111"])   // C (a crate)
        case .make:  return badge("k", holes: ["10001", "11011", "10101", "10001", "10001"])   // M
        case .test:  return badge("w", holes: ["11111", "00100", "00100", "00100", "00100"])   // T (a test run)
        case .other: return hammerBadge
        }
    }

    private static var buildCache: [String: BubbleArt] = [:]
    /// The bubble for a build: the tool's badge beside a hammer (two frames: up, down), a green check or a red cross.
    static func build(_ tool: BuildTool, _ phase: BuildPhase) -> BubbleArt? {
        let key = tool.rawValue + phase.rawValue
        if let hit = buildCache[key] { return hit }
        let right: (art: [String], x: Int, y: Int)
        switch phase {
        case .workA: right = (hammerUp, 9, 2)
        case .workB: right = (hammerDown, 9, 2)
        case .pass: right = (tick, 9, 3)
        case .fail: right = (cross, 9, 2)
        }
        guard let made = art(scene([(toolBadge(tool), 1, 1), right])) else { return nil }
        buildCache[key] = made
        return made
    }

    static let exclaimArt = art(exclaim)
    static let focusAArt = art(focusA)
    static let focusBArt = art(focusB)
    static let dotsArt = art(dots).tagged("dots")
    static let questionArt = art(question)
    static let heartArt = art(heart).tagged("heart")
    static let noteSingleArt = art(noteSingle)
    static let noteDoubleArt = art(noteDouble)
    static let claudeWorkAArt = art(claudeWorkA)
    static let claudeWorkBArt = art(claudeWorkB)
    static let claudeAskArt = art(claudeAsk)
    static let claudeDoneArt = art(claudeDone)


    static func image(_ rows: [String]) -> CGImage? {
        let h = rows.count, w = rows.map(\.count).max() ?? 0
        guard w > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                let rgb: (UInt8, UInt8, UInt8)
                switch ch {
                case "#": rgb = (16, 16, 16)
                case ".": rgb = (255, 255, 255)
                case "r": rgb = (213, 48, 31)
                case "b": rgb = (55, 98, 144)
                case "p": rgb = (232, 70, 96)
                case "o": rgb = (217, 119, 87)   // Claude orange
                case "g": rgb = (62, 160, 92)
                case "n": rgb = (150, 86, 48)    // cargo crate brown
                case "k": rgb = (96, 96, 104)    // make / other tools: graphite
                case "w": rgb = (86, 170, 238)   // sweat
                case "e": rgb = (150, 150, 160)  // strain
                case "s": rgb = (232, 168, 64)   // sand
                case "h": rgb = (255, 205, 215)
                case "y": rgb = (252, 196, 25)    // charger bolt / sad face
                default: continue
                }
                let i = (y * w + x) * 4
                bytes[i] = rgb.0; bytes[i + 1] = rgb.1; bytes[i + 2] = rgb.2; bytes[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
