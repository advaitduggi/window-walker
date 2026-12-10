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
        var overlap = 0.10, margin = 1.5, bar: Double?, table = false, usePrefs = false, canvas = true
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
            case "--no-canvas": canvas = false           // skip the working-width measurement (it decodes every direction of every animation)
            case "--bar-table": table = true            // print one row per animation: studio size / art against what the bar plays
            case "--saved-looks": usePrefs = true       // with --bar-table: use the looks saved in the real app's preferences instead of a fresh solve
            default: FileHandle.standardError.write(Data("unknown option \(args[i])\n".utf8)); exit(2)
            }
            i += 1
        }
        guard FileManager.default.fileExists(atPath: root) else { FileHandle.standardError.write(Data("sprite root not found: \(root)\n".utf8)); exit(2) }
        let realPrefs = NSDictionary(contentsOfFile: NSHomeDirectory() + "/Library/Preferences/local.windowwalker.plist") as? [String: Any] ?? [:]
        // An empty home: the preferences the solver reads are then empty (every buddy is unsized) and nothing is written to the real ones.
        let home = NSTemporaryDirectory() + "fitcheck-\(getpid())"
        try? FileManager.default.createDirectory(atPath: home + "/.window-walker", withIntermediateDirectories: true)
        setenv("WW_FIT_ROOT", (root as NSString).resolvingSymlinksInPath, 1); setenv("HOME", home, 1); setenv("CFFIXED_USER_HOME", home, 1)
        defer { try? FileManager.default.removeItem(atPath: home) }

        _ = NSApplication.shared
        LookSolver.barOverride = bar
        let d = AppDelegate()
        d.maxOverlap = overlap; d.topMargin = margin
        BarAudit.table = table; BarAudit.canvas = canvas; BarAudit.realPrefs = usePrefs ? realPrefs : nil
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
        flags += BarAudit.run(d, p, looks: looks)
        let hasMeta = PackMeta.entry(forFile: wa.file) != nil
        return Row(name: name, S: walk[0], offset: walk[1], gap: gap, overhang: over, binding: binding, animations: anims.count, lowClamps: anims.filter { $0.lowClamp }.count,
                   hasMeta: hasMeta, failed: failed, flags: flags, anims: anims,
                   readGap: read.map { -$0.top }, readOverhang: read?.overlap, headPicture: read?.topName, lowPicture: read?.ovName, pictures: readPics?.count)
    }
}

/// Bar against studio, per animation: the studio draws an animation's canvas `size` points tall from `variantLooks[key]`; the bar plays it through
/// `packLoader` / `extraSprite` under the key the event picks. This builds the sprite exactly as the bar does and compares the height of what is
/// drawn (tight box of non-transparent pixels, tallest picture) with what the studio shows, so a wrong key, file, clamp or cache entry shows up as a ratio.
enum BarAudit {
    static var table = false, canvas = true
    static var realPrefs: [String: Any]?

    /// Height of the drawn part as a share of the canvas height, over the tallest of up to 24 pictures.
    static func contentShare(_ frames: [CGImage]) -> Double {
        var best = 0.0
        let step = max(1, frames.count / 24)
        for f in stride(from: 0, to: frames.count, by: step).map({ frames[$0] }) {
            let w = f.width, h = f.height
            guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { continue }
            ctx.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
            let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
            var top = h, bottom = -1
            for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 { top = min(top, y); bottom = max(bottom, y); break } }
            if bottom >= top { best = max(best, Double(bottom - top + 1) / Double(h)) }
        }
        return best
    }
    /// The same share from the file itself (what the studio draws), at its own resolution.
    static func fileShare(_ file: String) -> Double {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil) else { return 0 }
        let n = CGImageSourceGetCount(src), step = max(1, n / 24)
        let frames = stride(from: 0, to: n, by: step).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) }
        return contentShare(frames)
    }

    /// The sprite's working width (see CanvasWidth.swift): per buddy the two reaches, the width and what set it, and whether anything still touches the layer's edge.
    static func canvasWidth(_ d: AppDelegate, _ p: String) -> [String] {
        let r = d.computeCanvasWidth(p)
        var flags: [String] = []
        let half = r.width / 2
        if r.capped, max(r.maxLeft, r.maxRight) > half - CanvasWidthWork.margin + 0.01 { flags.append(String(format: "working width capped at %.0f pt: reaches %.1f left (%@), %.1f right (%@)", r.width, r.maxLeft, r.leftBy, r.maxRight, r.rightBy)) }
        else if max(r.maxLeft, r.maxRight) > half + 0.01 { flags.append("a picture reaches past the working width") }
        if table || only(p) {
            print(String(format: "  working width %.0f pt: maxLeft %.1f (%@), maxRight %.1f (%@), widest natural canvas %.1f%@; %d of %d pictures already touch their own canvas edge in the source art", r.width, r.maxLeft, r.leftBy as NSString, r.maxRight, r.rightBy as NSString, r.widest, r.capped ? " [CAPPED]" : "", r.cutInSource, r.pictures))
            for (k, v) in r.perKey.sorted(by: { $0.key < $1.key }) where table { print(String(format: "      %-14@ reachLeft %.1f  reachRight %.1f", k as NSString, v.left, v.right)) }
        }
        return flags
    }
    static func only(_ p: String) -> Bool { false }

    static func run(_ d: AppDelegate, _ p: String, looks: [String: [Double]]) -> [String] {
        let defaults = d.defaults
        var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
        let before = all[p]
        var used = looks
        if let real = realPrefs {
            for k in ["variantLooks", "animSpeeds", "frameEdits", "eventAnims", "walkFaces", "spriteSettings"] { if let v = real[k] { defaults.set(v, forKey: k) } }
            used = d.variantLooks(for: p)
        } else { all[p] = looks; defaults.set(all, forKey: "variantLooks") }
        defer { var a = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]; a[p] = before; defaults.set(a, forKey: "variantLooks") }

        let variants = packVariants(of: p), extras = d.packExtras(for: p), load = d.packLoader(for: p)
        // The studio lists each mood the pack has and each extra except Hop / Charge (those are the cheer / work moods).
        var listed: [String] = []
        for s in PackState.allCases where variants[s] != nil { listed.append(s.rawValue) }
        for n in extras.keys.sorted() where n != "Hop" && n != "Charge" { listed.append("x:" + n) }

        // Which key each event plays under on the bar (Walker.gesture / desiredPack): the list is the usual order, `eventChoices` the owner's pick.
        let picks = d.eventChoices(for: p)
        func gestureKey(_ names: [String]) -> String? {
            for n in names {
                if n == "Hop" { if variants[.cheer] != nil { return "cheer" } }
                else if extras[n] != nil { return "x:" + n }
            }
            return nil
        }
        func asGestureName(_ k: String) -> String { k == "cheer" ? "Hop" : (k.hasPrefix("x:") ? String(k.dropFirst(2)) : "@" + k) }
        func playsGesture(_ event: String, _ usual: [String]) -> String? {
            var names = usual
            if let k = picks[event] { names.insert(asGestureName(k), at: 0) }
            for n in names {
                if n.hasPrefix("@") { if variants[PackState(rawValue: String(n.dropFirst())) ?? .walk] != nil { return String(n.dropFirst()) } }
                else if let k = gestureKey([n]) { return k }
            }
            return nil
        }
        var events: [(String, String)] = []
        for (e, u) in [("done", ["Roar", "Attack", "Strike", "Hop"]), ("notice", ["Hop"]), ("wake", ["Hop"])] { if let k = playsGesture(e, u) { events.append((e, k)) } }
        for (e, m) in [("success", "cheer"), ("failure", "sad"), ("trouble", "pain"), ("waiting", "idle"), ("stops", "idle")] {
            let k = picks[e] ?? (variants[PackState(rawValue: m) ?? .walk] != nil ? m : (m == "pain" && variants[.sad] != nil ? "sad" : nil))
            if let k { events.append((e, k)) }
        }
        var flags: [String] = []
        let name = spriteDisplayName(p)
        if table { print("\n== \(name): studio keys \(listed.joined(separator: " ")) ==\n  events: " + events.map { "\($0.0)->\($0.1)" }.joined(separator: "  ")) }
        for (e, k) in events where !listed.contains(k) && k != "walk" { flags.append("bar plays \(k) for \(e) but the studio has no tile for it") }

        for key in listed where key != "walk" {
            let saved = used[key]
            let studioSize = saved.map { $0[0] }
            let face: Int = saved.flatMap { $0.count > 5 ? Int($0[5]) : nil } ?? d.startRow(p, key)
            guard let studioArt = d.shownArt(of: p, key, face: face) else { continue }
            let sprite: Sprite?
            let barFile: String
            if key.hasPrefix("x:") { barFile = extras[String(key.dropFirst(2))] ?? ""; sprite = d.extraSprite(p, String(key.dropFirst(2)), file: barFile) }
            else if let st = PackState(rawValue: key), let v = variants[st] {
                barFile = d.variantArt(p, key, v, fallback: st == .idle ? d.idleArt(v) : v).file
                sprite = load?(st)
            } else { continue }
            let metric = d.variantMetrics(p, key)
            guard let sp = sprite, let first = sp.frames.first else { flags.append("\(key): the bar cannot load it"); continue }
            let want = studioSize ?? Double(metric.size)
            let studioContent = want * fileShare(studioArt.file)                       // the studio: canvas = size pt, drawn part = its share of it
            let barContent = Double(sp.size.height) * contentShare(sp.frames)         // the bar: the sprite it really gets
            let ratio = studioContent > 0 ? barContent / studioContent : 0
            let clamped = want < Double(sizeRange.lowerBound) || want > Double(sizeRange.upperBound)
            let sameFile = (barFile as NSString).standardizingPath == (studioArt.file as NSString).standardizingPath
            if table {
                print(String(format: "  %-12@ saved=%@ studio=%.1f bar=%.1f/%.1f ratio=%.3f%@ file=%@%@ face=%d frame0=%dx%d", key as NSString,
                             (saved.map { String(format: "[%.1f, %.1f, face %d]", $0[0], $0[1], $0.count > 5 ? Int($0[5]) : -1) } ?? "none") as NSString,
                             studioContent, barContent, Double(metric.size), ratio, (abs(ratio - 1) > 0.03 ? " <-- OFF" : "") as NSString,
                             (barFile as NSString).lastPathComponent as NSString, (sameFile ? "" : " (studio draws " + (studioArt.file as NSString).lastPathComponent + ")") as NSString,
                             face, first.width, first.height))
                if saved == nil { print("      no saved look: the bar falls back to the walk's size \(metric.size)") }
                if clamped { print("      size \(want) is outside sizeRange; the loader clamps it") }
            }
            // The pauses of a walk: the same pictures put on the walk layer's canvas (Walker.restSprites). `stretched` is what the layer showed before they were
            // placed: the whole picture squeezed into the walk's bounds.
            if key == "idle" || key.hasPrefix("x:"), let w = used["walk"], w.count > 1 {
                let walkFile = d.walkArt(p)
                if let ws = SpriteCache.shared.sprite(path: walkFile, scale: d.scale, height: CGFloat(w[0])) {
                    let m = d.variantMetrics(p, key)
                    // Size is checked on a canvas with room above and below: what the walk's own stage then cuts off (its top is the screen's edge, its bottom the lowest dip of a lowered picture) is only reported.
                    let tall = CGSize(width: ws.size.width, height: ws.size.height + 160)
                    let placedTall = sp.placed(on: tall, lift: m.offset - CGFloat(w[1]) + 60, scale: d.scale)
                    let stopContent = Double(tall.height) * contentShare(placedTall.frames)
                    let placed = sp.placed(on: ws.size, lift: m.offset - CGFloat(w[1]), scale: d.scale)
                    let cut = stopContent - Double(ws.size.height) * contentShare(placed.frames)
                    let stretched = Double(ws.size.height) * contentShare(sp.frames)
                    let stopRatio = studioContent > 0 ? stopContent / studioContent : 0
                    if table { print(String(format: "      at the stops: drawn %.1f pt (ratio %.3f)%@; before the fix it was stretched to %.1f pt (ratio %.3f)", stopContent, stopRatio, (cut > 0.5 ? String(format: ", %.1f pt of it outside the walk's stage (top edge or lowest dip)", cut) : "") as NSString, stretched, studioContent > 0 ? stretched / studioContent : 0)) }
                    if abs(stopRatio - 1) > 0.03 { flags.append(String(format: "%@ at a stop: drawn %.1f pt, studio %.1f pt (ratio %.2f)", key, stopContent, studioContent, stopRatio)) }
                }
            }
            if abs(ratio - 1) > 0.03 { flags.append(String(format: "%@: bar draws %.1f pt, studio %.1f pt (ratio %.2f)", key, barContent, studioContent, ratio)) }
            if saved == nil { flags.append("\(key): no saved look, the bar falls back to the walk's size") }
        }
        if canvas { flags += canvasWidth(d, p) }   // with the same looks in the preferences as the checks above
        return flags
    }
}
#endif
