import AppKit

/// Re-sync on demand: solves a buddy's animations against its walk again, for one buddy or every buddy, with a backup so it can be undone.
/// The same pipeline as `ensureLooks` (links, walk fit, rigid first-picture looks), run deliberately. Buddies are processed one at a time: the
/// solving happens on a utility queue, the storing on the main thread, so each buddy is stored atomically and a stopped run is consistent.
enum ResyncScope { case autoOnly, everything }

struct ResyncResult { var total = 0, done = 0, skipped = 0, cancelled = false }

extension AppDelegate {
    static let resyncBackupLimit = 40

    var resyncBackupCount: Int { (defaults.dictionary(forKey: "resyncBackup") ?? [:]).count }
    var canUndoResync: Bool { !((defaults.dictionary(forKey: "resyncBackup") ?? [:]).isEmpty) }

    /// Every buddy that is a pack (plain GIFs have no animations to line up).
    func allPackPaths() -> [String] { spriteGroups().flatMap { $0.files.map { $0.path } }.filter { !packVariants(of: $0).isEmpty } }

    /// Runs the re-sync over `paths`. Returns false when one is already running. `progress(done, total, name)` and `done` run on the main thread.
    /// `autoOnly` overwrites only looks the app wrote itself; `everything` discards the buddy's saved variation looks first (after a backup).
    /// A buddy's own walk size (one the user set) is never changed, in either scope.
    @discardableResult
    func resync(_ paths: [String], scope: ResyncScope, progress: ((Int, Int, String) -> Void)? = nil, done: ((ResyncResult) -> Void)? = nil) -> Bool {
        guard !resyncRunning else { return false }
        let list = paths.filter { !packVariants(of: $0).isEmpty }
        resyncRunning = true; resyncCancel = false; resyncCovered = Set(list)
        autoSyncWork?.cancel()
        let run = defaults.integer(forKey: "resyncRun") + 1
        defaults.set(run, forKey: "resyncRun")
        defaults.removeObject(forKey: "resyncBackup")   // a new run: the old undo is gone (autoOnly runs leave none either)
        var result = ResyncResult(); result.total = list.count
        let scale = self.scale

        func finish() {
            resyncRunning = false; resyncCovered = []; resyncProgress = nil
            SpriteCache.shared.clear()   // once, at the end
            result.cancelled = resyncCancel
            panel.refreshLive()
            done?(result)
        }
        func step(_ i: Int) {
            guard i < list.count, !resyncCancel else { return finish() }
            let path = list[i]
            resyncProgress = (i + 1, list.count, spriteDisplayName(path))
            progress?(i + 1, list.count, spriteDisplayName(path))
            let saved = variantLooks(for: path)
            // Ownership is explicit (`userSized`): a walk the user sized is never refitted; everything else is the app's to fit again.
            let owned = self.isUserSized(path)
            let refit = scope == .everything ? !owned : (!owned && (self.isAutoSized(path) || self.isUnsized(path).unsized))
            var start: [String: [Double]]?
            if scope == .everything { start = owned ? saved.filter { $0.key == "walk" } : [:] }
            else if refit { start = saved.filter { $0.key != "walk" } }   // refit the walk, keep the animation looks
            let bubble = [Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale)]
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let links = self?.computeLinks(path, scale: scale)
                let found = links.flatMap { l in self?.smartLooks(path, bubble: bubble, links: l, from: start, refitWalk: refit) } ?? [:]
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let links, !found.isEmpty {
                        self.storeResync(path, links: links, found: found, scope: scope, run: run, keepWalk: scope == .everything && owned ? saved["walk"] : nil, refit: refit)
                        result.done += 1
                    } else { result.skipped += 1 }   // nothing measurable: left as it was, not marked done
                    step(i + 1)
                }
            }
        }
        step(0)
        return true
    }

    /// Stores one buddy's result (main thread), after its backup for an `everything` run.
    private func storeResync(_ path: String, links: [String: [Int]], found: [String: [Double]], scope: ResyncScope, run: Int, keepWalk: [Double]?, refit: Bool) {
        storeLinks(path, links)
        backupResync(path, run: run)   // every run keeps what it changed, so Undo restores exactly this run's buddies
        if scope == .autoOnly {
            if refit, let w = found["walk"] {   // the walk is the app's: write the fitted one even if it differs from an older auto record
                setVariantLook(path: path, key: "walk", values: w)
                var auto = defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]] ?? [:]
                auto[path, default: [:]]["walk"] = w; defaults.set(auto, forKey: "autoLooks")
                storeWalkFit(path, size: w[0], offset: w[1]); setAutoSized(path, true)
            }
            applyAutoLooks(path, found, rerun: true)
        } else {
            var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
            all[path] = keepWalk.map { ["walk": $0] } ?? [:]
            defaults.set(all, forKey: "variantLooks")
            for (key, look) in found { setVariantLook(path: path, key: key, values: look) }
            var auto = defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]] ?? [:]
            auto[path] = found
            defaults.set(auto, forKey: "autoLooks")
            if let w = found["walk"] { storeWalkFit(path, size: w[0], offset: w[1]); setAutoSized(path, true) }
            if path == spritePath { reloadSprite(); installPack(path); refresh(); panel.refreshLive() }
        }
        settingsWindow?.resynced(path)
    }

    // MARK: Backup and undo

    private func backupResync(_ path: String, run: Int) {
        var snap: [String: Any] = ["run": run, "stamp": Date().timeIntervalSince1970]
        if let v = (defaults.dictionary(forKey: "variantLooks"))?[path] { snap["variantLooks"] = v }
        if let v = (defaults.dictionary(forKey: "autoLooks"))?[path] { snap["autoLooks"] = v }
        if let v = (defaults.dictionary(forKey: "smartLinks"))?[path] { snap["smartLinks"] = v }
        if let v = (defaults.dictionary(forKey: "spriteSettings"))?[path] { snap["settings"] = v }
        if let v = (defaults.dictionary(forKey: "spriteCanvasWidth"))?[path] { snap["canvasWidth"] = v }
        if let v = (defaults.dictionary(forKey: "bubbleCustom"))?[path] { snap["bubbleCustom"] = v }
        var all = defaults.dictionary(forKey: "resyncBackup") as? [String: [String: Any]] ?? [:]
        all[path] = snap
        while all.count > Self.resyncBackupLimit, let oldest = all.min(by: { ($0.value["stamp"] as? Double ?? 0) < ($1.value["stamp"] as? Double ?? 0) })?.key { all[oldest] = nil }
        defaults.set(all, forKey: "resyncBackup")
    }

    /// Puts back every buddy the last `everything` run changed (up to the limit kept). Returns how many were restored.
    @discardableResult
    func undoResync() -> Int {
        guard !resyncRunning, let all = defaults.dictionary(forKey: "resyncBackup") as? [String: [String: Any]] else { return 0 }
        let run = defaults.integer(forKey: "resyncRun")
        var n = 0
        func put(_ key: String, _ path: String, _ value: Any?) {
            var d = defaults.dictionary(forKey: key) ?? [:]
            d[path] = value
            defaults.set(d, forKey: key)
        }
        for (path, snap) in all where (snap["run"] as? Int) == run {
            put("variantLooks", path, snap["variantLooks"]); put("autoLooks", path, snap["autoLooks"])
            put("smartLinks", path, snap["smartLinks"]); put("spriteSettings", path, snap["settings"])
            put("bubbleCustom", path, snap["bubbleCustom"])
            put("spriteCanvasWidth", path, snap["canvasWidth"]); put("spriteCanvasSig", path, nil)   // the signature goes: the width is checked again against the restored looks
            if path == spritePath, let st = storedSettings(for: path) {
                spriteHeight = CGFloat(st.size); spriteOffset = CGFloat(st.offset)
                defaults.set(st.size, forKey: "size"); defaults.set(st.offset, forKey: "offset")
            }
            if path == spritePath { reloadSprite(); installPack(path); refresh() }
            settingsWindow?.resynced(path)
            n += 1
        }
        defaults.removeObject(forKey: "resyncBackup")
        panel.refreshLive()
        return n
    }

    // MARK: Entry points (panel, URL scheme)

    /// Re-syncs every buddy. `everything` asks first (it throws edits away) unless `confirm` is false; the panel's page and the URL scheme share this.
    func startResyncAll(_ scope: ResyncScope, confirm: Bool = true) {
        guard !resyncRunning else { return }
        let paths = allPackPaths()
        guard !paths.isEmpty else { return }
        if scope == .everything, confirm {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "Re-sync \(paths.count) buddies from scratch?"
            var text = "Every saved size, height and position of every animation is thrown away and solved again, including ones you edited. A size you gave a buddy's walk is kept. \"Undo last re-sync\" brings the previous looks back."
            if !((defaults.dictionary(forKey: "displayProfiles") ?? [:]).isEmpty) { text += " Display profiles are kept." }
            a.informativeText = text
            a.alertStyle = .warning
            a.addButton(withTitle: "Re-sync").hasDestructiveAction = true
            a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        runResync(paths, scope)
    }

    /// Runs and keeps the panel's progress line up to date.
    func runResync(_ paths: [String], _ scope: ResyncScope, done: ((ResyncResult) -> Void)? = nil) {
        syncMatched = 0; syncKept = 0
        let started = resync(paths, scope: scope, progress: { [weak self] i, n, name in
            self?.resyncMessage = "Re-syncing \(i) of \(n) · \(name)"; self?.resyncHint?.text = self?.resyncMessage ?? ""; self?.resyncStatus?(self?.resyncMessage ?? "")
        }, done: { [weak self] r in
            self?.resyncMessage = r.cancelled ? "Stopped after \(r.done) of \(r.total)" : "Done: \(r.done) re-synced" + (r.skipped > 0 ? ", \(r.skipped) skipped." : ".")
            if scope == .autoOnly, let m = self?.syncMatched, let k = self?.syncKept, k > 0 { self?.resyncMessage += " \(m) matched, \(k) kept as yours (custom)." }
            if self?.overlapMeaningChanged == true { self?.overlapMeaningChanged = false; self?.resyncMessage += " Your overlap setting now means a share of the buddy's height." }
            self?.resyncHint?.text = self?.resyncMessage ?? ""
            self?.resyncStatus?(self?.resyncMessage ?? ""); self?.resyncStatus = nil
            self?.panel.reload()
            done?(r)
        })
        if started { resyncMessage = "Re-syncing 0 of \(paths.count)…"; resyncHint?.text = resyncMessage; panel.reload() }
    }

    func cancelResync() { resyncCancel = true }
}
