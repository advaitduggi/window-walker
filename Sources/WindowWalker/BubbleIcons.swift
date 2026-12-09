import CoreGraphics
import Foundation

/// Pixel icons for the Mac-awareness reactions and the `say` API, built from the same character grids as every other bubble
/// (see Bubbles.swift). A small mark (tick, cross, bang) beside an icon says what happened to it.
enum AwarenessIcon: String, CaseIterable {
    case headphones, headphonesOff, drive, driveEject, drivePulled, display, displayOff, camera, hot, memory, lowPower, batteryFull, diskLow, downloaded, btLow, airdrop, recording, usbIn, usbOut, trophy, bell, bellFail, contextLow, contextFull
}

/// Pixel icons for the git buddy (see GitBuddy.swift).
enum GitIcon: String, CaseIterable { case rocket, download, merge, conflict, force }

extension Bubble {
    private static let rocketArt8 = ["...##...", "..#..#..", ".#.bb.#.", ".#.bb.#.", ".#....#.", "##....##", "#r#..#r#", "rr#..#rr", "..#yy#..", "...yy..."]
    private static let downloadArt8 = ["...bb...", "...bb...", "...bb...", "bb.bb.bb", ".bbbbbb.", "..bbbb..", "...bb...", "........", "########"]
    private static func mergeArt8(_ c: Character) -> [String] {
        ["cc....cc", "cc....cc", ".c....c.", "..c..c..", "...cc...", "...cc...", "...cc...", "..cccc..", "..cccc.."].map { String($0.map { $0 == "c" ? c : $0 }) }
    }
    private static var gitCache: [GitIcon: BubbleArt] = [:]

    static func git(_ icon: GitIcon) -> BubbleArt? {
        if let hit = gitCache[icon] { return hit }
        let parts: [(art: [String], x: Int, y: Int)]
        switch icon {
        case .rocket: parts = [(rocketArt8, 3, 0)]
        case .download: parts = [(downloadArt8, 3, 1)]
        case .merge: parts = [(mergeArt8("g"), 3, 1)]
        case .conflict: parts = [(mergeArt8("k"), 1, 1), (bang2, 10, 2)]
        case .force: parts = [(rocketArt8, 1, 0), (bang2, 10, 2)]
        }
        guard let made = art(scene(parts)).tagged(icon.rawValue) else { return nil }
        gitCache[icon] = made
        return made
    }

    private static let tick5 = ["....g", "...g.", "g.g..", ".g..."]
    private static let cross5 = ["r...r", ".r.r.", "..r..", ".r.r.", "r...r"]
    private static let bang2 = ["rr", "rr", "rr", "..", "rr"]

    private static let headphones = ["..####..", ".#....#.", "#......#", "#......#", "#k....k#", "#k....k#", "#k....k#", ".##..##."]
    private static let driveBody = [".######.", "#......#", "#kkkkkk#", "#kkkkkk#", "#.....g#", ".######."]
    private static let monitor = ["########", "#kkkkkk#", "#kkkkkk#", "#kkkkkk#", "#kkkkkk#", "########", "..####..", ".######."]
    private static let cameraBody = ["..####..", "########", "#kkkkkk#", "#kk##kk#", "#k#..#k#", "#kk##kk#", "########"]
    private static let thermometer = [".###.", "#...#", "#.r.#", "#.r.#", "#.r.#", "##r##", "#rrr#", ".###."]
    private static let chip = [".k.k.k.", "#######", "#kkkkk#", "#kkkkk#", "#kkkkk#", "#######", ".k.k.k."]
    private static let battery = ["#######.", "#ggggg##", "#ggggg##", "#ggggg#.", "#######."]
    private static let batteryLow = ["#######.", "#r....##", "#r....##", "#r....#.", "#######."]
    private static let airdropBody = [".bbbbbb.", "b......b", "b.bbbb.b", "b.b..b.b", "..b..b..", "...bb...", "...bb...", "........"]
    private static let recordDot = [".rrrr.", "rrrrrr", "rrrrrr", "rrrrrr", "rrrrrr", ".rrrr."]
    private static let usbPlug = ["..#..#..", "..#..#..", "########", "#kkkkkk#", "#kkkkkk#", ".#kkkk#.", "..#kk#..", "...##..."]
    private static let cup = ["oooooooo", "o.oooo.o", "o.oooo.o", ".oooooo.", "..oooo..", "...oo...", "...oo...", ".oooooo."]
    private static let bellBody = ["...oo...", "..oooo..", ".oooooo.", ".oooooo.", ".oooooo.", "oooooooo", "........", "...oo..."]
    /// A Claude spark beside a fuel gauge: nearly full (`o`) or brim-full and red (`r`). The context window is filling up.
    private static func gauge(_ c: Character, empty: Int) -> [String] {
        (["#####"] + (0..<6).map { $0 < empty ? "#...#" : "#ccc#" } + ["#####"]).map { String($0.map { $0 == "c" ? c : $0 }) }
    }
    private static let tray = ["...bb...", "...bb...", "bb.bb.bb", ".bbbbbb.", "..bbbb..", "...bb...", "#......#", "########"]

    private static var awarenessCache: [AwarenessIcon: BubbleArt] = [:]

    static func awareness(_ icon: AwarenessIcon) -> BubbleArt? {
        if let hit = awarenessCache[icon] { return hit }
        let parts: [(art: [String], x: Int, y: Int)]
        switch icon {
        case .headphones: parts = [(headphones, 1, 1), (tick5, 9, 3)]
        case .headphonesOff: parts = [(headphones, 1, 1), (cross5, 9, 2)]
        case .drive: parts = [(driveBody, 1, 2), (tick5, 9, 3)]
        case .driveEject: parts = [(driveBody, 1, 2)]
        case .drivePulled: parts = [(driveBody, 1, 2), (bang2, 11, 2)]
        case .display: parts = [(monitor, 1, 1), (tick5, 9, 3)]
        case .displayOff: parts = [(monitor, 1, 1), (cross5, 9, 2)]
        case .camera: parts = [(cameraBody, 3, 2)]
        case .hot: parts = [(thermometer, 2, 1), (bang2, 10, 2)]
        case .memory: parts = [(chip, 1, 1), (bang2, 10, 2)]
        case .lowPower: parts = [(battery, 3, 2)]
        case .batteryFull: parts = [(battery, 1, 3), (tick5, 9, 3)]
        case .diskLow: parts = [(driveBody, 1, 2), (bang2, 11, 2)]
        case .downloaded: parts = [(tray, 1, 1), (tick5, 9, 3)]
        case .btLow: parts = [(batteryLow, 1, 3), (bang2, 11, 2)]
        case .airdrop: parts = [(airdropBody, 1, 1), (tick5, 9, 3)]
        case .recording: parts = [(recordDot, 5, 3)]
        case .usbIn: parts = [(usbPlug, 1, 1), (tick5, 9, 3)]
        case .usbOut: parts = [(usbPlug, 1, 1), (cross5, 9, 2)]
        case .trophy: parts = [(cup, 4, 2)]
        case .bell: parts = [(bellBody, 1, 1), (tick5, 9, 3)]
        case .bellFail: parts = [(bellBody, 1, 1), (cross5, 9, 2)]
        case .contextLow: parts = [(sparkTiny, 0, 1), (gauge("o", empty: 1), 8, 1)]
        case .contextFull: parts = [(sparkTiny, 0, 1), (gauge("r", empty: 0), 8, 1)]
        }
        guard let made = art(scene(parts)).tagged(icon.rawValue) else { return nil }
        awarenessCache[icon] = made
        return made
    }

    // A 3x5 pixel font for `say?text=` (up to three characters fit in a bubble).
    private static let font: [Character: [String]] = [
        "A": ["###", "#.#", "###", "#.#", "#.#"], "B": ["##.", "#.#", "##.", "#.#", "##."], "C": ["###", "#..", "#..", "#..", "###"],
        "D": ["##.", "#.#", "#.#", "#.#", "##."], "E": ["###", "#..", "##.", "#..", "###"], "F": ["###", "#..", "##.", "#..", "#.."],
        "G": ["###", "#..", "#.#", "#.#", "###"], "H": ["#.#", "#.#", "###", "#.#", "#.#"], "I": ["###", ".#.", ".#.", ".#.", "###"],
        "J": ["..#", "..#", "..#", "#.#", "###"], "K": ["#.#", "#.#", "##.", "#.#", "#.#"], "L": ["#..", "#..", "#..", "#..", "###"],
        "M": ["#.#", "###", "###", "#.#", "#.#"], "N": ["##.", "#.#", "#.#", "#.#", "#.#"], "O": ["###", "#.#", "#.#", "#.#", "###"],
        "P": ["###", "#.#", "###", "#..", "#.."], "Q": ["###", "#.#", "#.#", "###", "..#"], "R": ["###", "#.#", "##.", "#.#", "#.#"],
        "S": ["###", "#..", "###", "..#", "###"], "T": ["###", ".#.", ".#.", ".#.", ".#."], "U": ["#.#", "#.#", "#.#", "#.#", "###"],
        "V": ["#.#", "#.#", "#.#", "#.#", ".#."], "W": ["#.#", "#.#", "###", "###", "#.#"], "X": ["#.#", "#.#", ".#.", "#.#", "#.#"],
        "Y": ["#.#", "#.#", ".#.", ".#.", ".#."], "Z": ["###", "..#", ".#.", "#..", "###"],
        "0": ["###", "#.#", "#.#", "#.#", "###"], "1": [".#.", "##.", ".#.", ".#.", "###"], "2": ["###", "..#", "###", "#..", "###"],
        "3": ["###", "..#", "###", "..#", "###"], "4": ["#.#", "#.#", "###", "..#", "..#"], "5": ["###", "#..", "###", "..#", "###"],
        "6": ["###", "#..", "###", "#.#", "###"], "7": ["###", "..#", "..#", ".#.", ".#."], "8": ["###", "#.#", "###", "#.#", "###"],
        "9": ["###", "#.#", "###", "..#", "###"],
        "!": [".#.", ".#.", ".#.", "...", ".#."], "?": ["###", "..#", ".##", "...", ".#."], ".": ["...", "...", "...", "...", ".#."],
        "-": ["...", "...", "###", "...", "..."], "+": ["...", ".#.", "###", ".#.", "..."], "%": ["#.#", "..#", ".#.", "#..", "#.#"],
        "/": ["..#", "..#", ".#.", "#..", "#.."], ":": ["...", ".#.", "...", ".#.", "..."],
    ]

    /// A bubble that says up to three characters ("OK", "42", "!!!"), or nil when there is nothing drawable.
    static func text(_ s: String) -> BubbleArt? {
        let chars = Array(s.uppercased().filter { font[$0] != nil }.prefix(3))
        guard !chars.isEmpty else { return nil }
        let width = chars.count * 4 - 1
        let start = (14 - width) / 2
        return art(scene(chars.enumerated().map { (font[$0.element]!.map { $0.replacingOccurrences(of: ".", with: ".") }, start + $0.offset * 4, 2) }))
    }

    /// Looks up a built-in bubble by name for `windowwalker://say?icon=` and `react/<name>`.
    static func named(_ name: String) -> BubbleArt? {
        if let g = GitIcon(rawValue: name.lowercased()) { return git(g) }
        if name.lowercased() == "pull" { return git(.download) }
        if let a = AwarenessIcon(rawValue: name.lowercased()) ?? AwarenessIcon.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) { return awareness(a) }
        switch name.lowercased() {
        case "heart": return heartArt
        case "bolt", "charger": return boltArt
        case "frown", "sad": return frownArt
        case "exclaim", "bang", "alert": return exclaimArt
        case "question", "?": return questionArt
        case "dots", "thinking": return dotsArt
        case "note", "music": return noteSingleArt
        case "context", "contextlow": return awareness(.contextLow)
        case "spark", "claude": return claudeWorkAArt
        case "hourglass", "focus": return focusAArt
        case "check", "tick", "done", "ok": return art(scene([(tick5, 4, 3)])).tagged("check")
        case "cross", "fail", "x": return art(scene([(cross5, 4, 2)])).tagged("cross")
        default: return nil
        }
    }
}
