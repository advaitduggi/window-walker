import AppKit

/// Smart integration: when a Pokémon is picked, once, its own animations are compared picture by picture so that going from one to another
/// (the hop that ends and the walk that carries on) lines up instead of snapping. Nothing is drawn or invented: for every animation it
/// only records which picture of the walk looks most like its first picture (where the walk may hand over to it) and which looks most like
/// its last (where the walk takes over again). The result is kept in the `smartLinks` default, `[sprite path: [animation key: [enter, exit]]]`,
/// and used by `Walker`: a gesture starts when the walk reaches its enter picture and the walk resumes at its exit picture.
extension AppDelegate {
    /// Which picture of the walk looks most like each animation's first and last picture, `[key: [enter, exit]]` (heavy: decodes every animation; call
    /// off the main thread). nil when the walk cannot be loaded; empty when there is nothing to compare. The data is always worked out, whatever the
    /// `smartIntegration` switch says: the switch only gates the hand-over at run time (`Walker.linkProvider`).
    func computeLinks(_ path: String, scale: CGFloat) -> [String: [Int]]? {
        var files: [String: String] = [:]
        for (state, f) in packVariants(of: path) where state != .walk && state != .sleep { files[state.rawValue] = f }
        for (n, f) in packExtras(for: path) { files["x:" + n] = f }
        guard let raw = loadSprite(path: path, scale: scale, height: 32) else { return nil }
        let walk = applyFrameEdit(raw, path: path, key: "walk")   // the pictures as the user edited them
        guard walk.frames.count > 1 else { return [:] }
        let walkSigs = walk.frames.map(Self.signature)
        var out: [String: [Int]] = [:]
        for (key, f) in files {
            guard let rawSp = loadSprite(path: f, scale: scale, height: 32) else { continue }
            let sp = applyFrameEdit(rawSp, path: path, key: key)
            guard let first = sp.frames.first, let last = sp.frames.last else { continue }
            func nearest(_ img: CGImage) -> Int {
                let s = Self.signature(img)
                return walkSigs.indices.min { Self.distance(walkSigs[$0], s) < Self.distance(walkSigs[$1], s) } ?? 0
            }
            out[key] = [nearest(first), nearest(last)]
        }
        return out
    }

    func storeLinks(_ path: String, _ links: [String: [Int]]) {
        var all = defaults.dictionary(forKey: "smartLinks") as? [String: [String: [Int]]] ?? [:]
        all[path] = links
        defaults.set(all, forKey: "smartLinks")
    }

    /// Compares the buddy's animations with its walk (off the main thread, a fraction of a second). Does nothing if it was done before, unless `force`
    /// (the pictures were altered): then the auto-written looks are solved again too.
    func integrateSmart(_ path: String?, force: Bool = false) {
        guard let path, !packVariants(of: path).isEmpty else { return }
        if !force, (defaults.dictionary(forKey: "smartLinks"))?[path] != nil { return }
        let scale = self.scale
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, let links = self.computeLinks(path, scale: scale) else { return }
            DispatchQueue.main.async {
                self.storeLinks(path, links)
                if self.autoSync { self.autoSyncLooks(path, rerun: force) }
            }
        }
    }

    /// THE first-open guarantee: whenever a buddy becomes current or is shown (picked, launched, browsed or edited in the studio, added to the quick
    /// swap) it has its looks. A buddy with none (no auto-written record, no saved walk look) is solved at once, off the main thread, and the result is
    /// STORED the same second (every animation's look, the auto record, the walk's size and stand height): never waiting for Save or for the bar. A buddy
    /// that has looks but no link data gets the links computed (and its auto-written looks refreshed). Idempotent; a pass already running for the buddy is
    /// not started twice. `then` runs on the main thread only when the pass stored something.
    func ensureLooks(_ path: String?, then: (() -> Void)? = nil) {
        guard let path, autoSync, !packVariants(of: path).isEmpty, !ensuring.contains(path), !resyncCovered.contains(path) else { return }
        let mine = (defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]])?[path] ?? [:]
        let hasLooks = !mine.isEmpty || variantLooks(for: path)["walk"] != nil
        let known = (defaults.dictionary(forKey: "smartLinks") as? [String: [String: [Int]]])?[path]
        if hasLooks, known != nil {
            if fitIsStale(path), !resyncRunning { runResync([path], .autoOnly) }   // one buddy, the one being used
            return
        }
        ensuring.insert(path)
        let scale = self.scale
        let bubble = [Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale)]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let links = known ?? self.computeLinks(path, scale: scale)   // (a) links
            let found = self.smartLooks(path, bubble: bubble, links: links)   // (b) the walk's fit, (c) the animations against it
            DispatchQueue.main.async {
                self.ensuring.remove(path)
                if let links, known == nil { self.storeLinks(path, links) }
                let wrote = self.applyAutoLooks(path, found, rerun: hasLooks)   // (d) stored now
                if wrote { then?() }   // (e) bar and studio refresh
            }
        }
    }

    /// Where the walk hands over to an animation and takes over again (frame numbers of the walk). The data exists whatever the `smartIntegration`
    /// switch says (the solver reads it); the switch only decides whether `Walker` uses it at run time.
    func smartLink(_ path: String?, _ key: String) -> (enter: Int, exit: Int)? {
        guard let path, let all = defaults.dictionary(forKey: "smartLinks") as? [String: [String: [Int]]], let v = all[path]?[key], v.count == 2 else { return nil }
        return (v[0], v[1])
    }

    /// Automatic Sync (`autoSync`, default on): after a buddy's animations were compared, every animation that has no look of its own yet gets the solver's
    /// (same drawn size, feet and body centre as the walk, fitted to the bar). Looks it wrote itself are remembered (`autoLooks`) so a rerun after the pictures
    /// changed (frame edits) refreshes only those, never one the user saved or edited since.
    func autoSyncLooks(_ path: String, rerun: Bool) {
        guard !resyncCovered.contains(path) else { return }   // a re-sync is about to solve it
        smartLooksAsync(path) { [weak self] found in self?.applyAutoLooks(path, found, rerun: rerun) }
    }

    /// Stores what the solver found (main thread): each look unless the user saved or edited one since (`record[key] == current` stays the rule), the auto
    /// record, and for a freshly fitted walk the buddy's own size and stand height. Nothing is written when nothing was measured (the walk could not be
    /// read, a pack still downloading): the buddy then stays "not done" and is retried the next time it is opened. Returns whether anything was stored.
    @discardableResult
    func applyAutoLooks(_ path: String, _ found: [String: [Double]], rerun: Bool) -> Bool {
        guard !found.isEmpty else { return false }
        let saved = variantLooks(for: path)
        var mine = (defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]]) ?? [:]
        var record = mine[path] ?? [:]
        var wrote = false
        for (key, look) in found.sorted(by: { $0.key == "walk" ? true : $1.key == "walk" ? false : $0.key < $1.key }) {
            let current = saved[key]
            if !appOwned(saved: current, record: record[key], userSizedWalk: key == "walk" && isUserSized(path)) { syncKept += 1; continue }   // the user's own look stays
            var look = look
            if let c = current, c.count > 6, look.count > 6 { for i in 2...6 { look[i] = c[i] } }   // only the fit (size, height, shift) is replaced; bubble, direction and flip stay
            setVariantLook(path: path, key: key, values: look)
            record[key] = look
            syncMatched += 1
            wrote = true
            if key == "walk" { storeWalkFit(path, size: look[0], offset: look[1]); setAutoSized(path, true) }
        }
        guard wrote else { return false }
        mine[path] = record
        defaults.set(mine, forKey: "autoLooks")
        if path == spritePath { reloadSprite(); installPack(path); refresh(); panel.refreshLive() }
        return true
    }

    /// The fitted walk becomes the buddy's own size and stand height (what the bar uses and the Size / Height controls show).
    func storeWalkFit(_ path: String, size: Double, offset: Double) {
        if path == spritePath {
            spriteHeight = CGFloat(size); spriteOffset = CGFloat(offset)
            defaults.set(size, forKey: "size"); defaults.set(offset, forKey: "offset")
            saveSpriteSettings()
        } else {
            var all = defaults.dictionary(forKey: "spriteSettings") as? [String: [String: Any]] ?? [:]
            var st = storedSettings(for: path) ?? SpriteSettings(speed: defaultSpeed, size: defaultSize, offset: 0, animation: 1, flip: isFlipped(path), wander: false)
            st.size = size; st.offset = offset
            all[path] = st.dictionary
            defaults.set(all, forKey: "spriteSettings")
        }
    }

    /// The walk's size or stand height changed: re-solve the animations whose looks the app wrote (never one the user saved), after a short pause so a
    /// run of changes costs one pass.
    func autoSyncFollowWalk() {
        guard autoSync, let path = spritePath, (defaults.dictionary(forKey: "autoLooks"))?[path] != nil else { return }
        autoSyncWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.autoSyncLooks(path, rerun: true) }
        autoSyncWork = w
        DispatchQueue.main.asyncAfter(owner: "SmartIntegration.autoSyncFollowWalk", deadline: .now() + 0.6, execute: w)
    }

    // MARK: Auto-sized buddies (the app chose the walk's size; it follows the bar and the overlap setting)

    var autoSizedPaths: [String] { ((defaults.dictionary(forKey: "autoSized") as? [String: Bool]) ?? [:]).filter { $0.value }.map { $0.key } }
    func isAutoSized(_ path: String) -> Bool { (defaults.dictionary(forKey: "autoSized") as? [String: Bool])?[path] == true }
    /// Ownership of a buddy's walk size is explicit: `userSized[path]` is true ONLY when the user changed this buddy's size or height (slider, studio Save,
    /// Re-sync). It is never inferred from a size value or from the absence of an auto record (the live / global size is leftover from another buddy).
    /// What the app itself wrote for this buddy's animations (the Auto fit), used to tell Auto from Custom.
    func autoRecord(_ path: String) -> [String: [Double]] { ((defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]]) ?? [:])[path] ?? [:] }
    /// ONE rule for "the app wrote this look, so Sync may replace it" (the studio's Auto / Custom uses it too): no saved look, or its size, height and sideways
    /// shift equal the app's own record within the studio's tolerances. Bubble fields, direction and flip are the user's to change without making it Custom.
    static func appOwned(saved: [Double]?, record: [Double]?, userSizedWalk: Bool) -> Bool {
        guard let saved, saved.count > 1 else { return true }
        if userSizedWalk { return false }
        guard let rec = record, rec.count > 1 else { return false }
        func sh(_ a: [Double]) -> Double { a.count > 7 ? a[7] : 0 }
        return abs(saved[0] - rec[0]) < 0.06 && abs(saved[1] - rec[1]) < 0.06 && abs(sh(saved) - sh(rec)) < 0.002
    }
    func appOwned(saved: [Double]?, record: [Double]?, userSizedWalk: Bool) -> Bool { Self.appOwned(saved: saved, record: record, userSizedWalk: userSizedWalk) }
    func isAppOwned(_ path: String, _ key: String) -> Bool {
        appOwned(saved: variantLooks(for: path)[key], record: autoRecord(path)[key], userSizedWalk: key == "walk" && isUserSized(path))
    }
    func setAutoRecord(_ path: String, _ key: String, _ values: [Double]) {
        var all = (defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]]) ?? [:]
        all[path, default: [:]][key] = values; defaults.set(all, forKey: "autoLooks")
    }
    func clearUserSized(_ path: String) {
        var d = (defaults.dictionary(forKey: "userSized") as? [String: Bool]) ?? [:]; d[path] = nil; defaults.set(d, forKey: "userSized")
        var a = (defaults.dictionary(forKey: "autoSized") as? [String: Bool]) ?? [:]; a[path] = true; defaults.set(a, forKey: "autoSized")
    }
    func isUserSized(_ path: String) -> Bool { (defaults.dictionary(forKey: "userSized") as? [String: Bool])?[path] == true }
    func markUserSized(_ path: String) {
        var all = defaults.dictionary(forKey: "userSized") as? [String: Bool] ?? [:]
        all[path] = true
        defaults.set(all, forKey: "userSized")
        setAutoSized(path, false)
    }

    /// A buddy nobody has sized: decided from STORED state only (never by comparing a size with the default): not user-sized, no saved walk look, no auto record.
    func isUnsized(_ path: String) -> (unsized: Bool, reason: String) {
        if isUserSized(path) { return (false, "userSized") }
        if variantLooks(for: path)["walk"] != nil { return (false, "hasWalkLook") }
        if (defaults.dictionary(forKey: "autoLooks"))?[path] != nil { return (false, "hasAutoLooks") }
        return (true, storedSettings(for: path) == nil ? "noStored" : "noWalkLook")
    }

    /// Once: a buddy whose saved walk look is not what the app wrote (differs from its auto record) and which carries no `autoSized` flag stays user-owned only when
    /// its saved size differs from the global `size` pref (a leftover of another buddy would have equalled it); otherwise it is not user-owned. When unsure the
    /// buddy is left alone (neither flag changes) and a Sync refits it.
    func migrateOwnership() {
        guard !defaults.bool(forKey: "ownershipV1") else { return }
        defaults.set(true, forKey: "ownershipV1")
        let globalSize = defaults.object(forKey: "size") as? Double ?? Double(defaultSize)
        let all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
        let auto = defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]] ?? [:]
        for (path, looks) in all {
            guard let w = looks["walk"], w.count > 1, auto[path]?["walk"] != w, !isAutoSized(path) else { continue }
            if abs(w[0] - globalSize) > 0.05 { var u = defaults.dictionary(forKey: "userSized") as? [String: Bool] ?? [:]; u[path] = true; defaults.set(u, forKey: "userSized") }
        }
    }

    func setAutoSized(_ path: String, _ on: Bool) {
        var all = defaults.dictionary(forKey: "autoSized") as? [String: Bool] ?? [:]
        if on { all[path] = true } else { all[path] = nil }
        defaults.set(all, forKey: "autoSized")
        setFitStamp(path, on ? currentFitKey : nil)
    }

    /// What an auto-sized buddy's fit was made under (the overlap setting and the bar's height). A buddy whose stamp differs is refitted
    /// when it is opened or picked, never in the background: only an explicit "Re-sync all buddies" touches every buddy.
    private var currentFitKey: String { "\(maxOverlap)|\(topMargin)|\(LookSolver.barPt)" }
    private func setFitStamp(_ path: String, _ key: String?) {
        var all = defaults.dictionary(forKey: "fitStamp") as? [String: String] ?? [:]
        all[path] = key; defaults.set(all, forKey: "fitStamp")
    }
    func fitIsStale(_ path: String) -> Bool {
        guard autoSizedPaths.contains(path), let stamp = (defaults.dictionary(forKey: "fitStamp") as? [String: String])?[path] else { return false }
        return stamp != currentFitKey
    }

    /// The bar's height or the overlap setting changed: the CURRENT buddy is fitted again if the app sized it. Other buddies are only marked stale
    /// (their stamp differs) and refit when they are picked or opened; nothing re-syncs every buddy unless the user clicks "Re-sync all buddies".
    func refitAutoSized() {
        guard let p = spritePath, autoSizedPaths.contains(p), FileManager.default.fileExists(atPath: p), !resyncRunning else { return }
        runResync([p], .autoOnly)
    }

    /// "Gap above the head": how far under the bar's top the app keeps a buddy's head. Like the overlap, it only applies to buddies the app sized.
    func setTopMargin(_ v: Double) {
        topMargin = min(max((v * 2).rounded() / 2, 0), 12)
        defaults.set(topMargin, forKey: "topMargin")
        refitAutoSized()
    }

    func setMaxOverlap(_ v: Double) {
        let old = maxOverlap
        maxOverlap = min(max((v * 100).rounded() / 100, 0), 0.4)   // whole percents, like the label (the raw slider value stored 0.1983 for "20%")
        defaults.set(maxOverlap, forKey: "maxOverlap")
        if maxOverlap != old { refitAutoSized() }   // `currentFitKey` carries the snapped value: one refit per real change
    }

    static let solverVersion = 5   // 5: overlap = bottom edge below the yellow line over drawn height (was an area share); 4: default overlap 10%, auto-sized buddies refitted once; 3: "unsized" from stored state + explicit ownership (`userSized`); 2: one rigid first-picture transform per variation, scale from meta.json

    /// Looks the app wrote with an older solver are recomputed once (only those still equal to what it recorded; a look the user saved or edited is never touched).
    func migrateSolver() {
        migrateOwnership()
        let old = defaults.integer(forKey: "solverVersion")
        guard old < Self.solverVersion else { return }
        defaults.set(Self.solverVersion, forKey: "solverVersion")
        if old < 5 {   // 5: the overlap measure changed (share of height, not area); buddies the app sized are fitted once more (user-sized ones are never touched)
            if defaults.object(forKey: "maxOverlap") != nil { overlapMeaningChanged = true }   // a value the user set stays, but now means height share
            var stamps = defaults.dictionary(forKey: "fitStamp") as? [String: String] ?? [:]
            for p in autoSizedPaths { stamps[p] = "solver\(old)" }   // every other auto-sized buddy is refitted when it is next picked
            defaults.set(stamps, forKey: "fitStamp")
            refitAutoSized()   // the current buddy only
        }
    }

    func setAutoSync(_ on: Bool) {
        autoSync = on
        defaults.set(on, forKey: "autoSync")
        if on { ensureLooks(spritePath) }
    }

    func setSmartIntegration(_ on: Bool) {
        smartIntegration = on
        defaults.set(on, forKey: "smartIntegration")
        if on { integrateSmart(spritePath) }
    }

    /// A small silhouette of a picture (alpha, 20 x 20 over the whole canvas; packs share one canvas, so places line up).
    private static func signature(_ img: CGImage) -> [UInt8] {
        let n = 20
        var px = [UInt8](repeating: 0, count: n * n)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return px }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        return px
    }
    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var d = 0
        for i in 0..<min(a.count, b.count) { d += abs(Int(a[i]) - Int(b[i])) }
        return d
    }

    /// "Sync smart settings": relative to the walk, every animation gets the size at which its first picture is as tall as the walk's first
    /// picture (a bounding box around what is drawn, height weighted far more than width, one scale for both), and the stand height that puts its feet where the walk's feet are. Written as each variation's own look (the studio's size and
    /// height; bubble values stay as they were). Returns how many animations were adjusted.
    func syncSmartSettings(_ path: String) -> Int {
        let looks = smartLooks(path)
        for (key, look) in looks { setVariantLook(path: path, key: key, values: look) }
        if !looks.isEmpty, path == spritePath { reloadSprite(); installPack(path) }   // the bar shows them at once
        return looks.count
    }

    /// The looks "Sync smart settings" works out (nothing is written: the studio stages them as unsaved edits, Save stores them). Every other animation
    /// is lined up against the walk with `LookSolver`: the same drawn size, the feet on the walk's ground line, the body centre where the walk's is,
    /// fitted to the bar. `bubble` = the bar's bubble (dx, dy, scale), read on the main thread when this runs elsewhere.
    func smartLooks(_ path: String, bubble: [Double]? = nil, links: [String: [Int]]? = nil, from saved: [String: [Double]]? = nil, refitWalk: Bool = false) -> [String: [Double]] {
        guard !packVariants(of: path).isEmpty else { return [:] }
        let existing = saved ?? variantLooks(for: path)   // `saved` (re-sync from scratch): the looks to start from instead of the stored ones
        func faceOf(_ key: String) -> Int {
            if let l = existing[key], l.count > 5 { return Int(l[5]) }
            return key == "walk" ? walkRow(for: path) : startRow(path, key)   // what the bar shows when nothing was saved
        }
        /// The picture of the file that is shown as picture `shown` of the animation, once the user's frame edits (order, start) are applied.
        func sourceFrame(_ key: String, _ shown: Int) -> Int {
            let ek = shownArt(of: path, key, face: faceOf(key)).map { Self.editKey(key, file: $0.file) } ?? key   // the edit made on the art the bar shows
            guard let e = frameEdit(path, ek), let r = e.range else { return shown }
            return e.seq[min(r.lowerBound + shown, e.seq.count - 1)]
        }
        func art(_ key: String, frame: Int? = nil) -> ArtMetrics? {
            guard let a = shownArt(of: path, key, face: faceOf(key)) else { return nil }
            return LookSolver.measure(file: a.file, mirror: a.mirror, frame: sourceFrame(key, frame ?? 0))
        }
        guard let walk = art("walk") else { return [:] }
        var base = existing["walk"] ?? []
        let st = storedSettings(for: path)
        var baseSize = base.count > 1 ? base[0] : (path == spritePath ? Double(spriteHeight) : (st?.size ?? Double(defaultSize)))
        var baseOffset = base.count > 1 ? base[1] : (path == spritePath ? Double(spriteOffset) : (st?.offset ?? 0))
        let baseShift = base.count > 7 ? base[7] : 0
        let b = bubble ?? [Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale)]
        var out: [String: [Double]] = [:]
        func linkOf(_ key: String) -> (enter: Int, exit: Int)? {
            if let links { return links[key].flatMap { $0.count == 2 ? ($0[0], $0[1]) : nil } }
            return smartLink(path, key)
        }
        var keys: [String] = []
        for (state, _) in packVariants(of: path) where state != .walk { keys.append(state.rawValue) }
        for (n, _) in packExtras(for: path) { keys.append("x:" + n) }
        var flags: [String: Bool] = [:], lows: [String: Bool] = [:]
        var vias: [String: (String, Double)] = [:]
        var walkAt: [Int: ArtMetrics] = [:]   // the walk measured at each distinct hand-over picture (measured once each)
        let walkArt = shownArt(of: path, "walk", face: faceOf("walk"))
        // Measure every animation's first picture against the walk's picture it hands over at (needed before the walk's own size can be decided).
        struct Item { var key: String; var m: ArtMetrics; var ref: ArtMetrics?; var ratio: Double? }
        var items: [Item] = []
        for key in keys {
            guard let m = art(key), m.firstArea > 0.02 else { continue }
            var ref: ArtMetrics?
            if let link = linkOf(key), link.enter >= 0, link.enter < walk.frameCount {   // no link yet, or out of range: the walk's medians
                if walkAt[link.enter] == nil { walkAt[link.enter] = art("walk", frame: link.enter) }
                ref = walkAt[link.enter]
            }
            let ratio = walkArt.flatMap { w in shownArt(of: path, key, face: faceOf(key)).flatMap { LookSolver.metaRatio(walkFile: w.file, artFile: $0.file) } }
            items.append(Item(key: key, m: m, ref: ref, ratio: ratio))
        }
        // A buddy nobody has sized (no saved walk look, and no size other than the default size / offset) gets its WALK fitted first: the largest size at which
        // no first picture's head passes the bar's top and the lowest pixel of none of them hangs more than `maxOverlap` of its drawn height below the yellow line (`LookSolver.fitSize`). A size the user
        // chose is never touched.
        // Fit when asked to (re-sync of a walk the app owns) or when the buddy is unsized by its STORED state; the live / global size is never an input.
        let doFit = refitWalk || isUnsized(path).unsized
        if doFit { base = []; baseSize = Double(defaultSize); baseOffset = 0 }
        var fitText = ""
        if doFit {
            // The walk is what the buddy does all day, so IT decides the size: its picture at frame 0 and at every hand-over (and its standing head height).
            // Other animations' first pictures are lined up to it afterwards and may stand taller than the bar (they are not fitted individually).
            let pics = LookSolver.fitPictures(walk: walk, walkAt: walkAt)
            let fit = LookSolver.fitSize(pics: pics, ground: walk.firstGroundY, barPt: LookSolver.barPt, maxOverlap: maxOverlap, topMargin: topMargin)
            baseSize = fit.size; baseOffset = fit.offset
            base = [baseSize, baseOffset, b[0], b[1], b[2], Double(faceOf("walk")), 0, 0]
            out["walk"] = base
            fitText = "S=\(String(format: "%.1f", fit.size)) walkOffset=\(String(format: "%.1f", fit.offset)) offset=\(String(format: "%.1f", fit.offset)) overlap=\(String(format: "%.3f", fit.overlap)) bottomEdge=\(String(format: "%.2f", fit.bottomEdge)) drawnH=\(String(format: "%.2f", fit.drawnH)) top=\(String(format: "%.2f", fit.top)) binding=\(fit.binding) topPic=\(fit.topName) ovPic=\(fit.ovName) walkGap=\(String(format: "%.1f", LookSolver.barPt - (fit.offset + walk.firstTop * fit.size))) pics=\(pics.count)"
        }
        for it in items {
            let key = it.key, m = it.m
            let r = LookSolver.resolve(walk: walk, walkRef: it.ref, ratio: it.ratio, walkSize: baseSize, walkOffset: baseOffset, walkShift: baseShift, art: m)
            var look = existing[key] ?? [baseSize, baseOffset, b[0], b[1], b[2], Double(faceOf(key))]
            while look.count < 8 { look.append(0) }
            look[0] = min(max(r.size, sizeRange.lowerBound), sizeRange.upperBound); look[1] = min(max(r.offset, variantOffsetRange.lowerBound), variantOffsetRange.upperBound); look[7] = r.shift
            out[key] = look
            flags[key] = r.clamped; lows[key] = r.lowClamped
            vias[key] = (r.via, r.pixelSize)
        }
        fitFlagsLock.lock(); fitReport[path] = fitText; fitFlagsLock.unlock()
        fitFlagsLock.lock(); fitFlags[path] = flags; lowFlags[path] = lows; solveVia[path] = vias; fitFlagsLock.unlock()
        return out
    }

    /// The pictures `smartLooks` hands to `LookSolver.fitSize` for this buddy's walk (its first picture and the picture at every hand-over), for the studio's
    /// readout. Same gathering as `smartLooks` (the saved links, the saved direction and frame edits), same `LookSolver.fitPictures`. Safe off the main thread.
    func walkFitPictures(_ path: String, links: [String: [Int]]? = nil) -> [LookSolver.FitPic]? {   // `links`: the audit's freshly computed ones (default: the saved links, as the studio uses)
        guard !packVariants(of: path).isEmpty else { return nil }
        let existing = variantLooks(for: path)
        func faceOf(_ key: String) -> Int {
            if let l = existing[key], l.count > 5 { return Int(l[5]) }
            return key == "walk" ? walkRow(for: path) : startRow(path, key)
        }
        func sourceFrame(_ key: String, _ shown: Int) -> Int {
            let ek = shownArt(of: path, key, face: faceOf(key)).map { Self.editKey(key, file: $0.file) } ?? key   // the edit made on the art the bar shows
            guard let e = frameEdit(path, ek), let r = e.range else { return shown }
            return e.seq[min(r.lowerBound + shown, e.seq.count - 1)]
        }
        func art(_ key: String, frame: Int? = nil) -> ArtMetrics? {
            guard let a = shownArt(of: path, key, face: faceOf(key)) else { return nil }
            return LookSolver.measure(file: a.file, mirror: a.mirror, frame: sourceFrame(key, frame ?? 0))
        }
        guard let walk = art("walk") else { return nil }
        var keys: [String] = []
        for (state, _) in packVariants(of: path) where state != .walk { keys.append(state.rawValue) }
        for (n, _) in packExtras(for: path) { keys.append("x:" + n) }
        var walkAt: [Int: ArtMetrics] = [:]
        for key in keys {
            guard let m = art(key), m.firstArea > 0.02, let link = links.map({ l in l[key].flatMap { $0.count == 2 ? ($0[0], $0[1]) : nil } }) ?? smartLink(path, key), link.enter >= 0, link.enter < walk.frameCount else { continue }
            if walkAt[link.enter] == nil { walkAt[link.enter] = art("walk", frame: link.enter) }
        }
        return LookSolver.fitPictures(walk: walk, walkAt: walkAt)
    }

    /// `smartLooks` off the main thread (measuring reads every animation's pictures); `done` runs on the main thread.
    func smartLooksAsync(_ path: String, done: @escaping ([String: [Double]]) -> Void) {
        let bubble = [Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale)]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = self?.smartLooks(path, bubble: bubble) ?? [:]
            DispatchQueue.main.async { done(found) }
        }
    }

    /// Which animations the last sync had to clamp at the largest size (for the studio's tile markers).
    func fitFlag(_ path: String, _ key: String) -> Bool? {
        fitFlagsLock.lock(); defer { fitFlagsLock.unlock() }
        return fitFlags[path]?[key]
    }

    /// Which animations needed a stand height below `variantOffsetRange` (feet could not reach the walk's line).
    func lowFlag(_ path: String, _ key: String) -> Bool? {
        fitFlagsLock.lock(); defer { fitFlagsLock.unlock() }
        return lowFlags[path]?[key]
    }
}
