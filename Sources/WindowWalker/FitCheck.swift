#if FITCHECK
import AppKit

/// Headless fit audit (`Scripts/fitcheck.sh`, built with `-D FITCHECK`): runs the same solver path the app uses (`computeLinks`, `smartLooks` with
/// `refitWalk`, `LookSolver.fitSize` / `resolve`) over every downloaded sprite pack and prints a report. No window, no run loop: `main.swift` calls
/// `FitCheck.run` before `NSApplication` starts. It reads the pictures and computes; it never writes preferences (HOME points to an empty temp folder
/// so even the defaults it reads are empty; the sprite root comes from WW_FIT_ROOT).
enum FitCheck {
    struct AnimRow: Codable { var key: String, size: Double, offset: Double, hRatio: Double, bodyErr: Double, feetErr: Double, via: String, lowClamp: Bool, clamped: Bool }
    struct Row: Codable {
        var name: String, S: Double, offset: Double, gap: Double, overhang: Double, binding: String
        var animations: Int, lowClamps: Int, hasMeta: Bool, failed: [String], flags: [String], anims: [AnimRow]
        // What the studio's readout (`LookSolver.achieved` over `walkFitPictures`) reads for the fitted walk (optional: older reports lack them).
        var readGap: Double? = nil, readOverhang: Double? = nil, headPicture: String? = nil, lowPicture: String? = nil, pictures: Int? = nil
    }
    struct Report: Codable { var barPt: Double, overlap: Double, margin: Double, rows: [Row] }

    static func run(_ args: [String]) {
        var root = NSHomeDirectory() + "/.window-walker/sprites", only: String?, limit = Int.max, jsonOut: String?, compare: String?
        var overlap = 0.10, margin = 1.5, bar: Double?
        var i = 0
        func next() -> String? { i += 1; return i < args.count ? args[i] : nil }
        while i < args.count {
            switch args[i] {
            case "--root": root = next() ?? root
            case "--only": only = next()
            case "--limit": limit = Int(next() ?? "") ?? limit
            case "--overlap": overlap = Double(next() ?? "") ?? overlap
            case "--margin": margin = Double(next() ?? "") ?? margin
            case "--bar": bar = Double(next() ?? "")
            case "--json": jsonOut = next()
            case "--compare": compare = next()
            default: FileHandle.standardError.write(Data("unknown option \(args[i])\n".utf8)); exit(2)
            }
            i += 1
        }
        guard FileManager.default.fileExists(atPath: root) else { FileHandle.standardError.write(Data("sprite root not found: \(root)\n".utf8)); exit(2) }
        // An empty home: the preferences the solver reads are then empty (every buddy is unsized) and nothing is written to the real ones.
        let home = NSTemporaryDirectory() + "fitcheck-\(getpid())"
        try? FileManager.default.createDirectory(atPath: home + "/.window-walker", withIntermediateDirectories: true)
        setenv("WW_FIT_ROOT", (root as NSString).resolvingSymlinksInPath, 1); setenv("HOME", home, 1); setenv("CFFIXED_USER_HOME", home, 1)
        defer { try? FileManager.default.removeItem(atPath: home) }

        _ = NSApplication.shared
        LookSolver.barOverride = bar
        let d = AppDelegate()
        d.maxOverlap = overlap; d.topMargin = margin
        var paths = d.allPackPaths().sorted { spriteDisplayName($0) < spriteDisplayName($1) }
        if let only { let q = only.lowercased(); paths = paths.filter { spriteDisplayName($0).lowercased().contains(q) } }
        paths = Array(paths.prefix(limit))
        guard !paths.isEmpty else { FileHandle.standardError.write(Data("no sprite packs under \(root)\n".utf8)); exit(2) }

        var rows: [Row] = []
        for p in paths {
            autoreleasepool {
                if let r = check(d, p, overlap: overlap, margin: margin) { rows.append(r) }
            }
        }
        let report = Report(barPt: LookSolver.barPt, overlap: overlap, margin: margin, rows: rows)
        if let jsonOut {
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            do { try enc.encode(report).write(to: URL(fileURLWithPath: jsonOut)) } catch { FileHandle.standardError.write(Data("cannot write \(jsonOut)\n".utf8)); exit(2) }
        }
        var shown = rows
        if let compare {
            guard let data = FileManager.default.contents(atPath: compare), let old = try? JSONDecoder().decode(Report.self, from: data) else { FileHandle.standardError.write(Data("cannot read \(compare)\n".utf8)); exit(2) }
            let was = Dictionary(old.rows.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            shown = rows.filter { r in
                guard let o = was[r.name] else { return true }
                return abs(o.S - r.S) > 0.05 || abs(o.offset - r.offset) > 0.05 || o.flags != r.flags
            }
            print("compared with \(compare): \(shown.count) of \(rows.count) changed")
        }
        shown.sort { ($0.flags.count, abs($0.gap - margin)) > ($1.flags.count, abs($1.gap - margin)) }
        print(String(format: "%-22@ %6@ %7@ %6@ %6@ %5@ %4@ %4@ %@", "buddy" as NSString, "S" as NSString, "offset" as NSString, "gap" as NSString, "hang%" as NSString, "anims" as NSString, "low" as NSString, "meta" as NSString, "flags" as NSString))
        for r in shown where compare != nil || !r.flags.isEmpty || (only != nil && shown.count <= 5) {
            print(String(format: "%-22@ %6.1f %7.1f %6.2f %6.1f %5d %4d %4@ %@", String(r.name.prefix(22)) as NSString, r.S, r.offset, r.gap, r.overhang * 100, r.animations, r.lowClamps, (r.hasMeta ? "yes" : "NO") as NSString, r.flags.joined(separator: "; ") as NSString))
        }
        if only != nil, shown.count <= 5 {
            for r in shown { print(String(format: "%@: size %.1f, offset %.1f, readout gap %.2f pt (head at picture %@, fitted against %d pictures), overlap %.1f%% (bottom at picture %@), solver binding %@", r.name as NSString, r.S, r.offset, r.readGap ?? 0, (r.headPicture ?? "-") as NSString, r.pictures ?? 0, (r.readOverhang ?? 0) * 100, (r.lowPicture ?? "-") as NSString, r.binding as NSString)) }
        }
        let flagged = rows.filter { !$0.flags.isEmpty }.count
        print("checked \(rows.count) buddies, \(flagged) flagged")
        exit(compare != nil ? 0 : (flagged == 0 ? 0 : 1))
    }

    static func check(_ d: AppDelegate, _ p: String, overlap: Double, margin: Double) -> Row? {
        let name = spriteDisplayName(p)
        let links = d.computeLinks(p, scale: 2)
        let looks = d.smartLooks(p, bubble: [0, 0, 1], links: links, from: [:], refitWalk: true)
        d.fitFlagsLock.lock(); let rep = d.fitReport[p] ?? ""; let vias = d.solveVia[p] ?? [:]; let clamp = d.fitFlags[p] ?? [:]; let low = d.lowFlags[p] ?? [:]; d.fitFlagsLock.unlock()
        guard let walk = looks["walk"] else { return Row(name: name, S: 0, offset: 0, gap: 0, overhang: 0, binding: "-", animations: 0, lowClamps: 0, hasMeta: false, failed: ["walk"], flags: ["walk could not be measured"], anims: []) }
        func field(_ k: String) -> Double? { rep.components(separatedBy: " ").first { $0.hasPrefix(k + "=") }.flatMap { Double($0.dropFirst(k.count + 1)) } }
        let binding = rep.components(separatedBy: " ").first { $0.hasPrefix("binding=") }.map { String($0.dropFirst(8)) } ?? "-"
        let top = field("top") ?? 0, over = field("overlap") ?? 0
        func face(_ k: String) -> Int { k == "walk" ? d.walkRow(for: p) : d.startRow(p, k) }
        guard let wa = d.shownArt(of: p, "walk", face: face("walk")), let w0 = LookSolver.measure(file: wa.file, mirror: wa.mirror) else { return nil }
        let canvasH = CGImageSourceCreateWithURL(URL(fileURLWithPath: wa.file) as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyPixelHeight] as? Double ?? 100
        let artPx = canvasH / walk[0]
        var anims: [AnimRow] = [], failed: [String] = [], flags: [String] = []
        var expected: [String] = []
        for (state, _) in packVariants(of: p) where state != .walk { expected.append(state.rawValue) }
        for (n, _) in d.packExtras(for: p) { expected.append("x:" + n) }
        for key in expected.sorted() {
            guard let l = looks[key], let va = d.shownArt(of: p, key, face: face(key)), let v = LookSolver.measure(file: va.file, mirror: va.mirror) else { failed.append(key); continue }
            let enter = links?[key].flatMap { $0.count == 2 ? $0[0] : nil }
            let w = enter.flatMap { $0 >= 0 && $0 < w0.frameCount ? LookSolver.measure(file: wa.file, mirror: wa.mirror, frame: $0) : nil } ?? w0
            let wBody = (enter == nil ? w0.bodyX : w.firstBodyX), wGround = (enter == nil ? w0.groundY : w.firstGroundY)
            let wx = (wBody - 0.5 + (walk.count > 7 ? walk[7] : 0)) * walk[0] * w0.aspect, vx = (v.firstBodyX - 0.5 + (l.count > 7 ? l[7] : 0)) * l[0] * v.aspect
            let wy = walk[1] + wGround * walk[0], vy = l[1] + v.firstGroundY * l[0]
            // Size match = the drawn silhouette (sqrt of the drawn area) of the first picture against the walk's hand-over picture, in points: what the solver equalises (poses differ in height, e.g. a crouch).
            let wH = walk[0] * w.firstArea, vH = l[0] * v.firstArea
            anims.append(AnimRow(key: key, size: l[0], offset: l[1], hRatio: wH > 0 ? vH / wH : 0, bodyErr: abs(vx - wx) * artPx, feetErr: abs(vy - wy) * artPx,
                                 via: vias[key]?.0 ?? "-", lowClamp: low[key] ?? false, clamped: clamp[key] ?? false))
        }
        let gap = -top
        let readPics = d.walkFitPictures(p, links: links)
        let read = readPics.map { LookSolver.achieved(pics: $0, size: walk[0], offset: walk[1], barPt: LookSolver.barPt) }
        if let read {
            // The readout must equal the solver's own result, and a freshly fitted Auto buddy must read its settings (unless the size was capped: binding "range").
            if abs(-read.top - gap) > 0.05 || abs(read.overlap - over) > 0.005 { flags.append(String(format: "readout %.2f pt / %.1f%% but the solver says %.2f / %.1f%%", -read.top, read.overlap * 100, gap, over * 100)) }
            if binding != "range" {
                if binding.contains("top"), abs(-read.top - margin) > 0.1 + 1e-6 { flags.append(String(format: "readout gap %.2f pt, setting %.2f", -read.top, margin)) }
                if binding.contains("overlap"), abs(read.overlap - overlap) > 0.01 { flags.append(String(format: "readout overlap %.1f%%, setting %.0f%%", read.overlap * 100, overlap * 100)) }
            }
        }
        if abs(gap - margin) > 0.25 { flags.append(String(format: "head gap %.2f (want %.2f)", gap, margin)) }
        if over > overlap + 0.01 { flags.append(String(format: "overhang %.1f%% > %.0f%%", over * 100, overlap * 100)) }
        if walk[0] < 20 || walk[0] > 120 { flags.append(String(format: "size %.1f outside 20-120", walk[0])) }
        // Animations sized from the pack's exact scale (meta.json) differ in drawn size on purpose (a sleeping or dancing pose); a pixel-matched one that is still off means the solver clamped or failed.
        let big = anims.filter { abs($0.hRatio - 1) > 0.15 && $0.via != "meta" }.map { $0.key }
        if !big.isEmpty { flags.append("drawn size off the walk's >15%: " + big.prefix(3).joined(separator: ",") + (big.count > 3 ? " +\(big.count - 3)" : "")) }
        let off = anims.filter { $0.bodyErr > 1 || $0.feetErr > 1 }.map { $0.key }
        if !off.isEmpty { flags.append("first picture off the walk's >1 px: " + off.prefix(3).joined(separator: ",") + (off.count > 3 ? " +\(off.count - 3)" : "")) }
        if !failed.isEmpty { flags.append("could not decode: " + failed.joined(separator: ",")) }
        let hasMeta = PackMeta.entry(forFile: wa.file) != nil
        return Row(name: name, S: walk[0], offset: walk[1], gap: gap, overhang: over, binding: binding, animations: anims.count, lowClamps: anims.filter { $0.lowClamp }.count,
                   hasMeta: hasMeta, failed: failed, flags: flags, anims: anims,
                   readGap: read.map { -$0.top }, readOverhang: read?.overlap, headPicture: read?.topName, lowPicture: read?.ovName, pictures: readPics?.count)
    }
}
#endif
