#if SELFTEST
import AppKit

/// Physical footprint of this process, in MB.
private func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return Double(info.phys_footprint) / 1_048_576
}

// Compiled only into the test build made by Scripts/selftest.sh (`swiftc -D SELFTEST`); the shipped app contains none of this.
// The test harness writes one command into $WW_TEST_DIR/cmd.txt and sends SIGUSR1; the answer is appended to out.log.
extension AppDelegate {
    func installSelfTest() {
        guard let dir = ProcessInfo.processInfo.environment["WW_TEST_DIR"] else { return }
        walker.onMetricsChanged = { [weak self] in self?.sizeCheckLater("metrics") }
        var outCount = 0   // lines written so far (a settings sub-command that prints its own report is not followed by the SETTINGS line)
        func out(_ s: String) {
            outCount += 1
            let line = s + "\n"
            if let h = FileHandle(forWritingAtPath: dir + "/out.log") { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!) }
            else { try? line.write(toFile: dir + "/out.log", atomically: true, encoding: .utf8) }
        }
        walker.setSpeed(90)   // quick walks and strolls
        offlineDelay = 0.6; wardrobeDelay = 0.1
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [self] in
            let words = ((try? String(contentsOfFile: dir + "/cmd.txt", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 1).map(String.init)
            let arg = words.count > 1 ? words[1] : ""
            // Every switch row of the settings panel (all four tabs are built up front, so none is hidden in a submenu).
            func rows() -> [SwitchRowView] { PanelView(app: self).switchRows }
            switch words.first ?? "" {
            case "state":
                out("STATE \(walker.selfTestInfo) icon=\(iconState) enabled=\(enabled) napEnabled=\(napEnabled) locked=\(locked) night=\(isNightNow) "
                    + "reactMusic=\(reactMusic) reactBattery=\(reactBattery) reactLock=\(reactLock) reactCurious=\(reactCurious) reactClaude=\(reactClaude) reactBuild=\(reactBuild) reactMeeting=\(reactMeeting) meeting=\(meeting) mine=speed:\(Double(walker.speed)),size:\(Double(spriteHeight)),flip:\(walker.flipped),wander:\(walker.wander) focusPhase=\(focusPhase) offline=\(offline) wardrobeOn=\(wardrobeOn) reactOffline=\(reactOffline) reactCalendar=\(reactCalendar) claudeSessions=\(claudeSessions.count) sprite=\((spritePath ?? "-") as NSString)")
            case "click":
                guard let r = rows().first(where: { $0.accessibilityLabel() == arg }) else { out("CLICK \(arg) no such row"); return }
                let ev = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
                r.mouseUp(with: ev)
                out("CLICK \(arg) row=\(r.isOn)")
            case "rows":
                out("ROWS " + rows().map { "\($0.accessibilityLabel() ?? "?")=\($0.isOn)" }.joined(separator: ", "))
            case "panel":   // the settings panel's structure
                let v = PanelView(app: self)
                out("PANEL tabs=\(v.tabs.map(\.title).joined(separator: "|")) hero=\(v.subviews.contains { $0 is HeroView }) sliders=\(v.subviews.filter { $0 is SliderRowView }.count) "
                    + "switches=\(v.switchRows.count) height=\(Int(v.preferredSize.height))")
            case "record":   // "record <seconds> <png path>": renders the overlay every few ms (answers when done): contact sheet + ghost / stall report
                let a = arg.split(separator: " ", maxSplits: 1).map(String.init)
                let rec = FrameRecorder(walker); FrameRecorder.live.append(rec)
                rec.run(seconds: Double(a.first ?? "") ?? 2, path: a.count > 1 ? a[1] : "/tmp/record.png") { r in FrameRecorder.live.removeAll(); out(r) }
            case "benchpanel":   // the time of each part of a ball click, in ms (main thread, nothing else running)
                func ms(_ f: () -> Void) -> String { let t = CACurrentMediaTime(); f(); return String(format: "%.1f", (CACurrentMediaTime() - t) * 1000) }
                var parts: [String] = []
                parts.append("willOpen=" + ms { panelWillOpen() })
                parts.append("buildView=" + ms { _ = PanelView(app: self) }); parts.append("[" + BuildLap.laps.joined(separator: " ") + "]")
                parts.append("fullShow=" + ms { panel.show() })
                panel.close()
                parts.append("didShow=" + ms { panelDidShow() })
                out("BENCHPANEL " + parts.joined(separator: " "))
            case "showpanel": panel.show(); out("SHOWPANEL shown=\(panel.isShown)")
            case "settings":   // "settings open|close|page <Title>|mood <state>|state": the full settings window with the preview stage
                let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
                let before = outCount
                switch parts.first ?? "state" {
                case "open": settingsWindow?.show()
                case "edit": settingsWindow?.editBuddy(parts.count > 1 ? parts[1] : "")
                case "close": settingsWindow?.close()
                case "page": settingsWindow?.testSelect(parts.count > 1 ? parts[1] : "Looks")
                case "mood": settingsWindow?.testMood(parts.count > 1 ? parts[1] : "walk")
                case "sync": settingsWindow?.testSync(); out("SYNCSTAGED saveDim=\(settingsWindow?.savedDim ?? true)")
                case "event": let w = (parts.count > 1 ? parts[1] : "").split(separator: " ").map(String.init); settingsWindow?.testEvent(w.first ?? "done", w.count > 1 ? w[1] : ""); out("EVENTS \(settingsWindow?.eventsInfo ?? "closed")")
                case "group": settingsWindow?.testGroup(parts.count > 1 ? parts[1] : "")
                case "size": settingsWindow?.testSize(Double(parts.count > 1 ? parts[1] : "40") ?? 40)
                case "looks": out("GROUPLOOKS \(settingsWindow?.testLooks() ?? "closed")")
                case "speed": settingsWindow?.testSpeed(Double(parts.count > 1 ? parts[1] : "1") ?? 1)
                case "save": settingsWindow?.testSave()
                case "wheel": settingsWindow?.testWheel(parts.count > 1 ? parts[1] : "anim")
                case "wheelclose": settingsWindow?.testCloseWheel()
                case "bubble": let nums = (parts.count > 1 ? parts[1] : "0 0").split(separator: " ").map { CGFloat(Double($0) ?? 0) }; settingsWindow?.testBubble(nums.first ?? 0, nums.count > 1 ? nums[1] : 0)
                case "smartsync":   // "smartsync" (writes the looks) or "smartsync <name>" (prints what Sync works out, twice: it must not change)
                    let name = parts.count > 1 ? String(parts[1]) : ""
                    if !name.isEmpty, let p = spriteMatching(name)?.path {
                        let one = smartLooks(p), two = smartLooks(p)
                        let line = one.sorted { $0.key < $1.key }.map { k, v in
                            let fl = fitFlag(p, k), lo = lowFlag(p, k) ?? false
                            let er = smartError(p, k, look: v, walkLook: one["walk"] ?? variantLooks(for: p)["walk"])   // against the walk this very solve produced, not whatever an earlier run stored
                            return "\(k): size=\(String(format: "%.1f", v[0])) offset=\(String(format: "%.1f", v[1])) shift=\(String(format: "%.3f", v.count > 7 ? v[7] : 0)) via=\(solveVia[p]?[k]?.0 ?? "-") pixelSize=\(String(format: "%.1f", solveVia[p]?[k]?.1 ?? 0)) clamped=\(fl ?? false) low=\(lo) bodyErr=\(er.map { String(format: "%.2f", $0.body) } ?? "-") feetErr=\(er.map { String(format: "%.2f", $0.feet) } ?? "-") \(smartExtra(p, k, v))"
                        }.joined(separator: " | ")
                        out("SMARTLOOKS n=\(one.count) idempotent=\(one == two) " + line)
                    } else if let p = spritePath { let n = syncSmartSettings(p); out("SMARTSYNC \(n) " + variantLooks(for: p).sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value[0])),\(Int($0.value[1]))" }.joined(separator: " ")) }
                case "frames": settingsWindow?.testFrames(parts.count > 1 ? String(parts[1]) : "open"); out(settingsWindow?.framesReport ?? "")
                case "side": out(settingsWindow?.sideReport() ?? "SIDE none")
                case "sidetoggle": settingsWindow?.toggleReactions(); out(settingsWindow?.sideReport() ?? "SIDE none")
                case "resolve": out("RESOLVE \(parts.count > 1 ? parts[1] : "") -> \(settingsWindow?.resolve(parts.count > 1 ? parts[1] : "") ?? "none")")
                case "tips": out(settingsWindow?.tipsReport() ?? "TIPS none")
                case "syncswitch":   // the one sync switch: "sync on|off" writes both prefs; prints them
                    setSync(parts.count > 1 && parts[1] == "on"); out("SYNC smart=\(smartIntegration) auto=\(autoSync)")
                case "replay": settingsWindow?.replayTour(); out(settingsWindow?.testInteract(["state"]) ?? "INTERACT none")
                case "act": out(settingsWindow?.testInteract(parts.count > 1 ? parts[1].split(separator: " ").map(String.init) : []) ?? "INTERACT none")
                case "layout": out(settingsWindow?.layoutReport(parts.count > 1 ? String(parts[1]) : "0") ?? "LAYOUT none")
                case "numclick": out("NUMCLICK " + (settingsWindow?.testNumClick() ?? "nil"))
                case "step": settingsWindow?.testStep(parts.count > 1 ? (Int(parts[1]) ?? 1) : 1)
                case "snap": settingsWindow?.testSnapshot(parts.count > 1 ? parts[1] : "/tmp/stage.png")
                case "extra": settingsWindow?.testShowExtra(parts.count > 1 ? parts[1] : "Attack")
                case "face": let fv = parts.count > 1 ? (Int(parts[1]) ?? 7) : 7; settingsWindow?.testFace(fv)
                case "react": settingsWindow?.testReaction(Int(parts.count > 1 ? String(parts[1]) : "0") ?? 0)
                default: break
                }
                if outCount == before { out("SETTINGS \(settingsWindow?.stateForTest ?? "closed") said=\(settingsWindow?.dialogueForTest ?? "")") }   // the last line answers the command: its own report, else the state
            case "looks":   // "looks roundtrip": export the document, change the current buddy, import it back, undo; prints what happened
                guard let path = spritePath else { out("LOOKS nobuddy"); return }
                setVariantLook(path: path, key: "walk", values: [41.5, -3.2, 0, 0, 1, 2, 0, 0.05])
                let data = (try? JSONSerialization.data(withJSONObject: looksDocument())) ?? Data()
                setVariantLook(path: path, key: "walk", values: [60, 0, 0, 0, 1, 2, 0, 0])
                let bad = parseLooks(Data("{\"format\":\"other\"}".utf8)) == nil
                let traversal = parseLooks(Data("{\"format\":\"windowwalker-looks\",\"version\":1,\"buddies\":{\"../../etc/x.gif\":{\"walkFaces\":1}}}".utf8))?.skipped
                guard let (m, skipped) = parseLooks(data) else { out("LOOKS parsefail"); return }
                applyLooks(m)
                let after = variantLooks(for: path)["walk"] ?? []
                undoLooksImport()
                let undone = variantLooks(for: path)["walk"] ?? []
                out("LOOKS buddies=\(m.count) skipped=\(skipped) rejectedOther=\(bad) traversalSkipped=\(traversal ?? -1) imported=\(after.first ?? 0) undone=\(undone.first ?? 0)")
            case "resync":   // "resync current|all <auto|everything>|undo|cancel|state": the on-demand re-sync (the run reports RESYNCDONE when it ends)
                let a = arg.split(separator: " ").map(String.init)
                let scope: ResyncScope = a.last == "everything" ? .everything : .autoOnly
                var seen: [Int] = []
                func go(_ paths: [String]) {
                    let ok = resync(paths, scope: scope, progress: { i, _, _ in seen.append(i) }, done: { r in
                        let mono = zip(seen, seen.dropFirst()).allSatisfy { $0 < $1 }
                        out("RESYNCDONE total=\(r.total) done=\(r.done) skipped=\(r.skipped) cancelled=\(r.cancelled) monotonic=\(mono)")
                    })
                    out("RESYNC started=\(ok)")
                }
                switch a.first ?? "state" {
                case "current": if let p = spritePath { go([p]) }
                case "all": go(allPackPaths())
                case "undo": out("RESYNC undone=\(undoResync())")
                case "cancel": cancelResync()
                default: break
                }
                if (a.first ?? "state") == "state" || a.first == "cancel" { out("RESYNC running=\(resyncRunning) undo=\(canUndoResync) walk=\(variantLooks(for: spritePath)["walk"].map { String(describing: $0) } ?? "-") work=\(variantLooks(for: spritePath)["work"].map { String(describing: $0) } ?? "-")") }
            case "fit":   // "fit <name> [overlap 0-0.4]": the auto size the solver would choose for that buddy (nothing is stored)
                let a = arg.split(separator: " ").map(String.init)
                let keep = maxOverlap
                if a.count > 1, let o = Double(a[1]) { maxOverlap = o }
                if let p = spriteMatching(a.first ?? "")?.path {
                    _ = smartLooks(p, from: [:], refitWalk: true)
                    fitFlagsLock.lock(); let t = fitReport[p] ?? "-"; fitFlagsLock.unlock()
                    let un = isUnsized(p)
                    out("FIT unsized=\(un.unsized) reason=\(un.reason) overlapSetting=\(maxOverlap) barPt=\(LookSolver.barPt) \(t)")
                } else { out("FIT none") }
                maxOverlap = keep
            case "fitglobal":   // "fitglobal <name> <global size> [owned]": forget the buddy's stored looks, leave a leftover global size, run the first fit
                let a = arg.split(separator: " ").map(String.init)
                if a.count > 1, let p = spriteMatching(a[0])?.path, let g = Double(a[1]) {
                    for k in ["variantLooks", "autoLooks", "autoSized", "userSized", "spriteSettings", "smartLinks"] {
                        var d = defaults.dictionary(forKey: k) ?? [:]; d[p] = nil; defaults.set(d, forKey: k)
                    }
                    if a.count > 2 { markUserSized(p) }
                    defaults.set(g, forKey: "size"); if p == spritePath { spriteHeight = CGFloat(g) }
                    let looks = smartLooks(p)
                    fitFlagsLock.lock(); let t = fitReport[p] ?? "-"; fitFlagsLock.unlock()
                    let un = isUnsized(p)
                    out("FITGLOBAL global=\(g) unsized=\(un.unsized) fitted=\(looks["walk"] != nil) \(t)")
                } else { out("FITGLOBAL none") }
            case "offsetranges":   // the walk's range stays -24...24; variations may go to variantOffsetRange; the window covers the lowest one
                let tp = "/__offsetranges__"
                setVariantLook(path: tp, key: "x:Swing", values: [90, -41, 0, 0, 1, 2, 0, 0])
                let back = variantLooks(for: tp)["x:Swing"]?[1] ?? 0
                var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]; all[tp] = nil; defaults.set(all, forKey: "variantLooks")
                let walkClamp = stored(-80.0, offsetRange, 0)
                let base = (NSScreen.screens.first?.visibleFrame.maxY ?? 0) - 2
                let bottom = walker.window.frame.minY - base
                out("OFFSETRANGES walk=\(offsetRange.lowerBound)...\(offsetRange.upperBound) variant=\(variantOffsetRange.lowerBound)...\(variantOffsetRange.upperBound) saved=\(back) walkClamp=\(walkClamp) windowBottom=\(bottom)")
            case "looksolver":   // two synthetic pictures of the same figure on different canvases (known shrink): Sync must line them up; plus the bar-fit rules
                func gif(_ path: String, canvas: (Int, Int), figure: (Int, Int), bottom: Int, left: Int) {
                    let cs = CGColorSpaceCreateDeviceRGB()
                    var frames: [CGImage] = []
                    for _ in 0..<3 {
                        let c = CGContext(data: nil, width: canvas.0, height: canvas.1, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        c.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 1)); c.fill(CGRect(x: left, y: bottom, width: figure.0, height: figure.1))
                        frames.append(c.makeImage()!)
                    }
                    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "com.compuserve.gif" as CFString, frames.count, nil)!
                    for f in frames { CGImageDestinationAddImage(d, f, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary) }
                    CGImageDestinationFinalize(d)
                }
                let dir = (dir as NSString).appendingPathComponent("solver"); try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                // the walk: a 40x60 figure on a 100x120 canvas, feet 10 up, centred. the hop: the same figure drawn at half size (fit 0.5) on a 200x240 canvas, feet 6 up, 24 px right of centre.
                gif(dir + "/walk.gif", canvas: (100, 120), figure: (40, 60), bottom: 10, left: 30)
                gif(dir + "/hop.gif", canvas: (200, 240), figure: (20, 30), bottom: 6, left: 106)
                if let w = LookSolver.measure(file: dir + "/walk.gif", mirror: false), let h = LookSolver.measure(file: dir + "/hop.gif", mirror: false) {
                    let r = LookSolver.resolve(walk: w, walkSize: 20, walkOffset: 3, walkShift: 0, art: h)   // no meta.json for these: the scale comes from the first pictures
                    let drawnW = 20 * (w.firstTop - w.firstGroundY), drawnH = r.size * (h.firstTop - h.firstGroundY)
                    let feetW = 3 + w.firstGroundY * 20, feetH = r.offset + h.firstGroundY * r.size
                    let centreW = (w.firstBodyX - 0.5) * 20 * w.aspect, centreH = (h.firstBodyX - 0.5 + r.shift) * r.size * h.aspect
                    let report = "SOLVER height=\(abs(drawnW - drawnH) < 0.5) feet=\(abs(feetW - feetH) < 0.5) centre=\(abs(centreW - centreH) < 0.5) via=\(r.via) exact=\(abs(LookSolver.resolve(walk: w, ratio: 4, walkSize: 20, walkOffset: 3, walkShift: 0, art: h).size - 80) < 0.01) size=\(String(format: "%.1f", r.size)) off=\(String(format: "%.1f", r.offset)) shift=\(String(format: "%.3f", r.shift))"
                    out(report)
                }
            case "shiftcheck":   // "shiftcheck <name>": the baked sideways shift lands at the same screen x for mirrored / plain art and a flipped / unflipped walk
                guard let p = spriteMatching(arg.isEmpty ? "Weedle" : arg)?.path else { out("SHIFTCHECK none"); break }
                let saved = variantLooks(for: p)["work"], wasFlipped = walker.flipped
                var xs: [String] = [], ok = true
                for face in [2, 6] { for flip in [false, true] {
                    setVariantLook(path: p, key: "work", values: [30, 0, 0, 0, 1, Double(face), 0, 0.1])
                    walker.flipped = flip
                    let w = 100
                    var frames: [CGImage] = []
                    for cx in [30, 50, 70] {   // three pictures with the figure in different places: the shift must move every one by the same amount
                        let c = CGContext(data: nil, width: w, height: w, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: cx - 10, y: 40, width: 20, height: 20))
                        frames.append(c.makeImage()!)
                    }
                    guard let sp = withSpeed(Sprite(frames: frames, delays: [0.1, 0.1, 0.1], size: CGSize(width: 30, height: 30)), p, "work", padTo: 30), sp.frames.count == 3 else { ok = false; continue }
                    var shifted: [Double] = []
                    for (n, img) in sp.frames.enumerated() {
                        guard let rc = CGContext(data: nil, width: w, height: w, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { ok = false; continue }
                        rc.draw(img, in: CGRect(x: 0, y: 0, width: w, height: w))
                        let px = rc.data!.assumingMemoryBound(to: UInt8.self)
                        var sx = 0.0, cnt = 0.0
                        for y in 0..<w { for x in 0..<w where px[(y * w + x) * 4 + 3] > 128 { sx += Double(x) + 0.5; cnt += 1 } }
                        let was = Double([30, 50, 70][n]), got = cnt > 0 ? (flip ? Double(w) - sx / cnt : sx / cnt) : -99
                        // mirrored art flips the figure about the centre; the screen position of the shifted one is checked against the mirrored original
                        let expect = (face == 6 ? Double(w) - was : was) + 10
                        shifted.append(got - expect)
                    }
                    let screenX = 60 + (shifted.map { abs($0) }.max() ?? 99)   // 60 when every frame landed where the same rigid shift puts it
                    xs.append(String(format: "%.1f", screenX))
                    if abs(screenX - 60) > 0.6 { ok = false }
                } }
                setVariantLook(path: p, key: "work", values: saved ?? []); if saved == nil { var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]; all[p]?["work"] = nil; defaults.set(all, forKey: "variantLooks") }
                walker.flipped = wasFlipped
                out("SHIFTCHECK ok=\(ok) x=\(xs.joined(separator: "/"))")
            case "ensurelooks":   // "ensurelooks <name|path> [use|direct|off]": wipes the buddy's looks, then opens it through an entry point and reports what got stored
                let a = arg.split(separator: " ").map(String.init)
                let p = a.first.flatMap { $0.hasPrefix("/") ? $0 : spriteMatching($0)?.path } ?? ""
                let mode = a.count > 1 ? a[1] : "direct"
                func wipe() { for k in ["variantLooks", "autoLooks", "spriteSettings", "smartLinks"] { var all = defaults.dictionary(forKey: k) ?? [:]; all[p] = nil; defaults.set(all, forKey: k) } }
                func report(_ tag: String) -> String {
                    let v = variantLooks(for: p), auto = (defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]])?[p] ?? [:]
                    let st = storedSettings(for: p), links = (defaults.dictionary(forKey: "smartLinks") as? [String: [String: [Int]]])?[p]
                    let barPt = LookSolver.barPt
                    var walkTop = -1.0
                    if let w = v["walk"], let sa = shownArt(of: p, "walk", face: Int(w.count > 5 ? w[5] : 2)), let m = LookSolver.measure(file: sa.file, mirror: sa.mirror) { walkTop = w[1] + m.topMedian * w[0] }
                    return "ENSURE \(tag) keys=\(v.keys.sorted().joined(separator: ",")) walk=\(v["walk"] != nil) auto=\(auto.count) settings=\(st != nil) size=\(st.map { String(format: "%.1f", $0.size) } ?? "-") offset=\(st.map { String(format: "%.1f", $0.offset) } ?? "-") links=\(links?.count ?? -1) walkTop=\(String(format: "%.1f", walkTop)) barPt=\(String(format: "%.1f", barPt)) busy=\(ensuring.contains(p)) look=\(v.sorted { $0.key < $1.key }.map { "\($0.key):" + $0.value.map { String(format: "%.2f", $0) }.joined(separator: ",") }.joined(separator: ";"))"
                }
                if mode == "empty" {   // a pack whose walk cannot be read: nothing is stored as "done", and the next open tries again
                    let d = (dir as NSString).appendingPathComponent("emptypack"); try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
                    for f in ["walk.gif", "cheer.gif"] { try? Data("not a picture".utf8).write(to: URL(fileURLWithPath: d + "/" + f)) }
                    let ep = d + "/walk.gif"
                    ensureLooks(ep)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                        let auto = (defaults.dictionary(forKey: "autoLooks"))?[ep]
                        ensureLooks(ep)
                        out("ENSUREEMPTY wroteAuto=\(auto != nil) retried=\(ensuring.contains(ep))")
                    }
                    break
                }
                wipe()
                if mode == "off" { smartIntegration = false }
                if mode == "use" { useSprite(p) } else { ensureLooks(p) }
                let first = report("t0")
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [self] in
                    let one = report("done")
                    ensureLooks(p)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                        let two = report("done")
                        if mode == "off" { smartIntegration = true }
                        // a look the user saved is never overwritten by a later pass
                        var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
                        all[p]?["work"] = [33, 1, 0, 0, 1, 2, 0, 0.05]; defaults.set(all, forKey: "variantLooks")
                        autoSyncLooks(p, rerun: true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                            out("ENSURE kept=\(variantLooks(for: p)["work"]?.first == 33) work=\(variantLooks(for: p)["work"] ?? []) stable=\(one == two) first=\(first.contains("walk=false")) " + one + " ## TWO " + two)
                        }
                    }
                }
            case "dprofile":   // "dprofile display <id> | save | size <n> | state": look profiles per display
                let a = arg.split(separator: " ").map(String.init)
                switch a.first ?? "state" {
                case "display": testDisplay = a.count > 1 ? a[1] : nil; lastDisplayID = mainDisplay?.id; reconcileDisplayProfile()
                case "save": saveDisplayProfile()
                case "size": setSize(Double(a.count > 1 ? a[1] : "40") ?? 40)
                default: break
                }
                out("DPROFILE display=\(mainDisplay?.id ?? "-") size=\(Int(spriteHeight)) profiles=\(profilesOf(spritePath).map { "\($0.id):\(Int($0.size))" }.joined(separator: ","))")
            case "flair": walker.selfTestFlair { out("FLAIR \($0)") }
            case "groupsprof":
                let t0 = CFAbsoluteTimeGetCurrent(); let g = spriteGroups(); let t1 = CFAbsoluteTimeGetCurrent(); _ = spriteGroups(); let t2 = CFAbsoluteTimeGetCurrent()
                out("GROUPSPROF groups=\(g.count) buddies=\(g.reduce(0) { $0 + $1.files.count }) first=\(Int((t1 - t0) * 1000))ms second=\(Int((t2 - t1) * 1000))ms")
            case "fakeball": testFakeBall = arg == "on"
            case "noticeprobe":
                let parts = arg.split(separator: " ").map(String.init)
                noticeProbe(Int(parts.first ?? "") ?? 60, parts.count > 1 ? parts[1] : "steady", Array(parts.dropFirst(2))) { out("PROBE \($0)") }
            case "recallsample": walker.selfTestRecall { out("RECALL \($0)") }
            case "trace": walker.selfTestTrace(seconds: Double(arg) ?? 1.5) { out("TRACE \($0)") }
            case "layers": walker.selfTestLayers(seconds: Double(arg) ?? 2) { out("LAYERS \($0)") }
            case "spawn": walker.selfTestSpawn { out("SPAWN \($0)") }
            case "issue":   // "issue <title>": raises an issue as a failed build would
                raiseIssue(arg.isEmpty ? "A build failed" : arg, "test detail")
                out("ISSUE count=\(issues.count) unseen=\(issuesUnseen)")
            case "help":   // "help open|close|state": the fixed-size Help & Symbols window
                let h = HelpWindowController.shared
                switch arg.split(separator: " ").first.map(String.init) ?? "state" {
                case "open": h.show()
                case "close": h.window?.close()
                default: break
                }
                let w = h.window
                let m = w.map { $0.styleMask }
                out("HELP shown=\(w?.isVisible ?? false) closable=\(m?.contains(.closable) ?? false) resizable=\(m?.contains(.resizable) ?? false) miniaturizable=\(m?.contains(.miniaturizable) ?? false) size=\(Int(w?.frame.width ?? 0))x\(Int(w?.contentView?.frame.height ?? 0)) freed=\(w == nil)")
            case "encroll":   // "encroll [n]": n seeded wild spawns, their tier shares and the first 20 names
                let all = EncounterData.species(in: Pokedex.folderURL())
                var rng = SeededRNG(seed: 1), history = SpawnHistory(), tiers: [Rarity: Int] = [:], first: [String] = []
                let n = Int(arg) ?? 200
                for _ in 0..<n {
                    guard let s = Spawner.roll(all, history: history, using: &rng) else { break }
                    history.add(s.id); tiers[Rarity.of(s), default: 0] += 1
                    if first.count < 20 { first.append(s.name) }
                }
                EncounterData.reset()
                out("ENCROLL species=\(all.count) n=\(n) " + Rarity.allCases.map { "\($0.rawValue)=\(tiers[$0] ?? 0)" }.joined(separator: " ") + " first=\(first.joined(separator: ","))")
            case "dex":   // "dex seen <id>|catch <id> [shiny]|clear|state": the Pokédex store (nothing can be caught in play yet)
                let parts = arg.split(separator: " ").map(String.init)
                let id = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
                switch parts.first ?? "state" {
                case "seen": dex.addEncounter(id)
                case "catch": recordCatch(id, shiny: parts.contains("shiny"))
                case "clear": for k in ["caught", "encountered", "metSpecies", "metSpeciesDone", "dexTypeDone"] { defaults.removeObject(forKey: k) }
                default: break
                }
                let c = dex.caught
                out("DEX caught=\(c.count) times=\(c.values.reduce(0) { $0 + $1.count }) shiny=\(c.values.filter(\.shiny).count) encountered=\(dex.encountered.count) met=\(dex.met.count) \(trophyText)")
            case "wild":   // "wild state|now [id]|run": the wild encounters (stage E3)
                let parts = arg.split(separator: " ").map(String.init)
                if parts.first == "now" { wild.spawn(id: parts.count > 1 ? Int(parts[1]) : nil) }
                if parts.first == "run" { wild.dismiss(fled: true) }
                if parts.first == "snap", parts.count > 1 { wild.testSnapshot(parts[1]) }
                if parts.first == "studio", parts.count > 1 { out("STUDIO \(settingsWindow?.testBattlePage(parts[1], parts.count > 2 ? parts[2] : "") ?? "-") saved=\(eventChoices(for: spritePath)["move1"] ?? "-")"); settingsWindow?.close() }
                if parts.first == "hover", parts.count > 1 { out("HOVER \(wild.box?.testHover(Int(parts[1]) ?? 0) ?? "-")") }
                if parts.first == "fight" { wild.act(.fight) }
                if parts.first == "fallen" { wild.fight?.battle.testWeaken() }   // the next hit knocks it out
                if parts.first == "letgo" { wild.act(.run) }
                if parts.first == "dodge" { wild.act(.dodge) }
                if parts.first == "throw" { wild.act(.throwNow) }
                if parts.first == "buddyat", parts.count > 1 { wild.actor?.placeBuddy(CGFloat(Double(parts[1]) ?? 0)) }
                if parts.first == "move", parts.count > 1 { wild.act(.move(Int(parts[1]) ?? 0)) }
                if parts.first == "ball", parts.count > 1, let b = Ball(rawValue: parts[1]) { wild.act(.ball(b)) }
                out("WILD \(wild.testInfo)")
            case "battle":   // "battle [n]": n seeded fights, best move each turn: turn counts, losses, and that a seed replays
                let all = EncounterData.species(in: Pokedex.folderURL())
                defer { EncounterData.reset() }
                guard all.count > 30 else { out("BATTLE no data"); return }
                var rng = SeededRNG(seed: 7), turns: [Int: Int] = [:], lost = 0
                let n = Int(arg) ?? 500
                for i in 0..<n {
                    guard let w = Spawner.roll(all, history: SpawnHistory(), using: &rng) else { break }
                    var b = Battle(you: Fighter(all[Int.random(in: all.indices, using: &rng)]), wild: w, seed: UInt64(i))
                    while b.outcome == .ongoing && b.turns < 60 { _ = b.turn(use: Battle.best(b.you, against: b.wild)) }
                    turns[b.turns, default: 0] += 1
                    if b.outcome == .youFainted { lost += 1 }
                }
                var a = Battle(you: Fighter(all[24]), wild: all[3], seed: 3), c = Battle(you: Fighter(all[24]), wild: all[3], seed: 3)
                out("BATTLE n=\(n) lost=\(lost) turns=\(turns.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")) replay=\(a.turn(use: 0) == c.turn(use: 0))")
            case "panelnav":   // "panelnav <page title>|back|home": slide pages in and out, report where the panel is
                let v = PanelView(app: self)
                var trail: [String] = []
                for step in arg.split(separator: ">").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                    if step == "back" { v.back(animated: false) } else if step == "home" { v.select(-1, animated: false) } else { v.push(step, animated: false) }
                    trail.append(v.currentTitle)
                }
                out("PANELNAV trail=\(trail.joined(separator: ">")) height=\(Int(v.preferredSize.height)) hero=\(!(v.subviews.first { $0 is HeroView }?.isHidden ?? true)) switches=\(v.switchRows.count)")
            case "reactgroups":   // the Reactions groups and how many are on
                out("GROUPS " + reactionGroups().map { "\($0.title)=\($0.onCount)/\($0.items.count)" }.joined(separator: ";"))
            case "cause":   // "cause fake cpu|memory": pick the culprit from canned ps output; "cause scan": a real scan; "cause state"
                let ps = """
                  100     1   2.0  90000 launchd
                  200   100 180.0 400000 Fake Browser Helper
                  201   100 150.0 700000 Fake Browser Helper (Renderer)
                  202   100  90.0 800000 Fake Browser
                  300   100  40.0 300000 Idle Tool
                  400     1 900.0   2000 kernel_task
                """
                let rows = ProcessSnapshot.parse(ps)
                let owner: ProcessSnapshot.Owner = { pid in (200...202).contains(pid) ? (name: "Fake Browser", appPid: 202) : nil }
                switch arg {
                case "fake cpu", "fake memory":
                    let c = ProcessSnapshot.culprit(rows, kind: arg == "fake cpu" ? .cpu : .memory, owner: owner)
                    out("CAUSE rows=\(rows.count) name=\(c?.name ?? "none") amount=\(c?.amount ?? "-") canQuit=\(c?.canQuit ?? false) status=\(c?.status ?? "-")")
                case "fake quiet":
                    let c = ProcessSnapshot.culprit(rows.filter { $0.pid == 300 || $0.pid == 100 }, kind: .cpu, owner: owner)
                    out("CAUSE quiet=\(c == nil)")
                case "scan":   // the real ps, with the strain forced on
                    strain.thermal = .serious; reactStrain = true; scanStrainCause(force: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                        out("CAUSE scanned name=\(strainCause?.name ?? "none") active=\(strainActive)")
                    }
                case "inject":   // a known cause so the panel can be checked
                    strain.thermal = .serious; reactStrain = true
                    strainCause = StrainCause(kind: .cpu, name: "Fake Browser", cpu: 340, memoryMB: 1200, appPid: nil)
                    refresh()
                    let v = PanelView(app: self)
                    out("CAUSE injected status=\(statusText()) homeHasHint=\(v.homeTextForTest.contains("Fake Browser"))")
                case "clear":
                    strain.thermal = .nominal; strain.memory = .normal; strainCause = nil; scanStrainCause()
                    out("CAUSE cleared status=\(statusText())")
                default: out("CAUSE state active=\(strainActive) name=\(strainCause?.name ?? "none")")
                }
            case "picker":   // "picker open <franchise|All>", "picker search <text>", "picker close"
                let p = arg.split(separator: " ", maxSplits: 2).map(String.init)
                panelFilter = p.count > 1 ? p[1] : nil
                let v = PanelView(app: self)
                v.setPicker(open: p.first != "close")
                if p.first == "search" { v.picker?.search(p.count > 2 ? p[2] : "") }
                out("PICKER open=\(v.pickerOpen) width=\(Int(v.preferredSize.width)) rows=\(v.pickerRowCountForTest) \(v.picker?.testInfo ?? "") text=\(v.pickerTitleForTest)")
                panelFilter = nil
            case "closepanel": panel.close(); out("CLOSEPANEL")
            case "panelstate":   // is the real popover open, how tall, and are its tiles alive
                let w = NSApp.windows.first { $0.className.contains("Popover") }
                out("PANELSTATE ball=\(ballPoint() != nil) shown=\(panel.isShown) tiles=\(panel.view?.pickerRowCountForTest ?? 0) popoverWindow=\(w != nil) height=\(Int(w?.frame.height ?? 0)) view=\(panel.view != nil)")
            case "aware":   // "aware audio on|off", "aware drive mounted|ejected|pulled", "aware display on|off", "aware thermal <state>", "aware memory <level>", "aware lowpower on|off", "aware shot"
                let p = arg.split(separator: " ").map(String.init)
                let on = p.count > 1 && p[1] == "on"
                switch p.first ?? "" {
                case "audio": awareness.onAudio?("Test AirPods", on)
                case "drive": awareness.onVolume?(p.count > 1 && p[1] == "pulled" ? .pulled : p.count > 1 && p[1] == "ejected" ? .ejected : .mounted, "Test Drive")
                case "display": awareness.onDisplay?(on)
                case "thermal": awareness.onThermal?(p.count > 1 && p[1] == "critical" ? .critical : p.count > 1 && p[1] == "serious" ? .serious : p.count > 1 && p[1] == "fair" ? .fair : .nominal, false)
                case "memory": awareness.onMemory?(p.count > 1 && p[1] == "critical" ? .critical : p.count > 1 && p[1] == "warning" ? .warning : .normal)
                case "lowpower": awareness.onLowPower?(on, false)
                case "shot": awareness.onScreenshot?()
                case "download": awareness.onDownload?()
                case "disk": awareness.onDiskLow?(2.5)
                case "btlow": awareness.onBtLow?("Test Mouse", 15)
                case "airdrop": awareness.onAirDrop?()
                case "recorder": awareness.onRecorder?("Test Recorder")
                case "usb": awareness.onUSB?("Test Device", on)
                case "reset": lastStrainBubble = .distantPast
                default: break
                }
                out("AWARE \(walker.selfTestInfo)")
            case "trophy":   // "trophy init" (nothing earned yet), "trophy walked <mm>", "trophy met", "trophy state"
                let p = arg.split(separator: " ").map(String.init)
                switch p.first ?? "" {
                case "init": defaults.set([String](), forKey: "trophies"); trophyShown = nil
                case "walked": defaults.set(Double(p.count > 1 ? p[1] : "0") ?? 0, forKey: "walkedMM"); checkTrophies()
                default: break
                }
                out("TROPHY earned=\(trophiesEarned.count) last=\(trophyShown ?? "none") text=\(trophyText) \(walker.selfTestInfo)")
            case "greet":   // "greet <days ago last greeted, -1 = never> <streak>": the first unlock of a day
                let p = arg.split(separator: " ").compactMap { Int($0) }
                if p.count == 2 {
                    if p[0] < 0 { defaults.removeObject(forKey: "greetDay") }
                    else { defaults.set(Calendar.current.date(byAdding: .day, value: -p[0], to: Calendar.current.startOfDay(for: Date())), forKey: "greetDay") }
                    defaults.set(p[1], forKey: "greetStreak")
                }
                greetIfNewDay()
                out("GREET streak=\(defaults.integer(forKey: "greetStreak")) day=\(defaults.object(forKey: "greetDay") != nil)")
            case "gift":   // "gift <minutes away>": what the buddy brings back after that long
                bringGifts(away: (Double(arg) ?? 30) * 60, delay: 0.2)
                out("GIFT count=\(Self.giftCount(away: (Double(arg) ?? 30) * 60)) \(treasureText)")
            case "say":   // "say icon=heart", "say text=OK tier=urgent" (the same path as windowwalker://say)
                var kv: [String: String] = [:]
                for part in arg.split(separator: " ") { let x = part.split(separator: "=", maxSplits: 1).map(String.init); if x.count == 2 { kv[x[0]] = x[1] } }
                lastSay = .distantPast
                let ok = handleSay(icon: kv["icon"], text: kv["text"], tier: kv["tier"], seconds: kv["seconds"].flatMap(Double.init))
                out("SAY ok=\(ok) \(walker.selfTestInfo)")
            case "packreact":   // "packreact <state>": a short stop in one of the pack's feelings (what a Mac event would do)
                if let st = PackState(rawValue: arg) { walker.react(st, seconds: 3) }
                out("PACKREACT \(walker.selfTestInfo)")
            case "packinfo":   // "packinfo <walk file>": is it a pack, what is it called, which moods has it
                let v = packVariants(of: arg)
                out("PACKINFO name=\(spriteDisplayName(arg)) moods=\(v.keys.map(\.rawValue).sorted().joined(separator: ","))")
            case "sheet":   // "sheet <png> <cols> <rows> <count> <fps>": slice, save as an APNG, read it back like a buddy
                let p = arg.split(separator: " ").map(String.init)
                guard p.count == 5, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p[0]) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { out("SHEET bad args"); return }
                let g = SpriteSheet.guess(width: img.width, height: img.height)
                let cells = SpriteSheet.slice(img, cols: Int(p[1]) ?? 1, rows: Int(p[2]) ?? 1, count: Int(p[3]) ?? 1)
                let dest = URL(fileURLWithPath: p[0] + ".out.png")
                let wrote = SpriteSheet.write(frames: cells, fps: Double(p[4]) ?? 8, to: dest)
                let back = loadSprite(path: dest.path, scale: 2, height: 48)
                out("SHEET looks=\(SpriteSheet.looksLikeSheet(URL(fileURLWithPath: p[0]))) guess=\(g.cols)x\(g.rows) wrote=\(wrote) frames=\(back?.frames.count ?? -1) delay=\(String(format: "%.3f", back?.delays.first ?? 0))")
            case "notch":   // what the primary screen reports, and what the portal logic does with it
                if let n = Walker.hardwareNotch() { out("NOTCH has=true l=\(n.l) r=\(n.r) width=\(n.r - n.l) \(walker.selfTestPortal(notchL: n.l, notchR: n.r))") } else { out("NOTCH has=false") }
            case "notchadj":   // "notchadj <shift> <pad> [commit]": the sliders' live step (or release); reports the portal span and the guide lines
                let p = arg.split(separator: " ").compactMap { Double($0) }
                let commit = arg.hasSuffix("commit")
                setNotchShift(p.first ?? 0, commit: commit); setNotchPad(p.count > 1 ? p[1] : 0, commit: commit)
                let n = walker.notchSpan()
                out("NOTCHADJ span=\(n.map { "\($0.l),\($0.r)" } ?? "none") guide=\(walker.selfTestGuideLayers) saved=\(defaults.double(forKey: "notchShift")),\(defaults.double(forKey: "notchPad"))")
            case "git":   // "git <ok|fail|conflict> <kind> [force]": what the zsh hook would send
                let p = arg.split(separator: " ").map(String.init)
                handleGit(p.first ?? "", kind: p.count > 1 ? p[1] : "", force: p.count > 2)
                out("GIT \(walker.selfTestInfo)")
            case "notchdefault":   // "notchdefault on|off": the Default portal switch
                setNotchDefault(arg == "on")
                let n = walker.notchSpan()
                out("NOTCHDEFAULT span=\(n.map { "\($0.l),\($0.r)" } ?? "none") use=\(walker.notchUseDefault) saved=\(defaults.double(forKey: "notchShift")),\(defaults.double(forKey: "notchPad"))")
            case "portalsample": out("PORTALSAMPLE \(walker.selfTestSampleJumps(seconds: Double(arg) ?? 10))")
            case "resetbuddy": resetBuddy(); out("RESETBUDDY \(walker.selfTestInfo)")
            case "feet":   // the lowest point of the body in stage coordinates (0 = the bar's bottom edge) and the actor's own feet point
                let w = walker!, host = w.stageLayer ?? w.spriteLayer
                let b = w.bodyLayer.presentation() ?? w.bodyLayer
                let ys = [CGPoint(x: 0, y: 0), CGPoint(x: b.bounds.width, y: 0), CGPoint(x: 0, y: b.bounds.height), CGPoint(x: b.bounds.width, y: b.bounds.height)].map { b.convert($0, to: host.presentation() ?? host).y }
                let a = w.spriteLayer.presentation() ?? w.spriteLayer
                out("FEET minY=\(String(format: "%.2f", ys.min() ?? 0)) maxY=\(String(format: "%.2f", ys.max() ?? 0)) actorY=\(String(format: "%.2f", a.position.y)) artH=\(String(format: "%.1f", w.sprite.size.height)) art=\(w.artKey)")
            case "beats":   // beat sheets: scenarios whose results are read back with "beats log" after a pause (see Scripts/selftest.sh)
                let w = walker!
                func beat(_ name: String, _ at: Beat.At) -> Beat { let t0 = CACurrentMediaTime(); return Beat(at: at, name: name) { w.beatLog.append(String(format: "run:%@@%.2f", name, CACurrentMediaTime() - t0)) } }
                let parts = arg.split(separator: " ").map(String.init)
                switch parts.first ?? "" {
                case "clear": w.cancelBeats(why: "test"); w.beatLog = []; out("BEATS cleared")
                case "log": out("BEATS \(w.beatLog.joined(separator: " ")) pending=\(w.beatsPending) sheets=\(w.beatSheets.count)")
                case "order": w.playBeats([beat("c", .offset(0.30)), beat("a", .offset(0.10)), beat("b", .offset(0.20)), beat("b2", .offset(0.20))]); out("BEATS order started")
                case "cancel": w.playBeats([beat("x", .offset(0.30)), beat("y", .offset(0.50))]); let n = w.cancelBeats(why: "test"); out("BEATS cancelled \(n)")
                case "owner": w.playBeats(owner: "o", [beat("old", .offset(0.30))]); w.playBeats(owner: "o", [beat("new", .offset(0.30))]); out("BEATS owner started")
                case "peak":   // the body peaks at 0.4 s; the beat must land there, the end beat just after 1.0 s
                    w.bodyLease = nil; let c = w.bodyBegin(.gesture, duration: 1.0, peak: 0.4)
                    w.playBeats([beat("peak", .peak(fallback: 9)), beat("end", .end(fallback: 9))]); _ = c; out("BEATS peak started")
                case "required":   // required <cancelled|finished> <required|bodyLeads|independent>
                    let how = parts.count > 1 ? parts[1] : "cancelled", link: CueLink = parts.count > 2 ? (parts[2] == "required" ? .required : parts[2] == "bodyLeads" ? .bodyLeads : .independent) : .required
                    w.bodyLease = nil; let c = w.bodyBegin(.gesture, duration: 0.6)
                    w.playBeats(link: link, [beat("late", .end(fallback: 9))])
                    w.bodyEnd(c, how == "finished" ? .finished : how == "preempted" ? .preempted : .cancelled); out("BEATS required \(how) \(link)")
                case "sleep":   // a pending beat must not survive the buddy going to sleep
                    w.playBeats([beat("z", .offset(0.5))]); w.goToSleep(force: true); out("BEATS sleep started asleep=\(w.asleep) pending=\(w.beatsPending)")
                case "spam": for _ in 0..<300 { w.playBeats(owner: "spam", [beat("s", .offset(0.2))]) }; for i in 0..<200 { w.playBeats([beat("n\(i)", .offset(0.05 + Double(i % 7) * 0.02))]) }; out("BEATS spam pending=\(w.beatsPending) sheets=\(w.beatSheets.count)")
                case "wake": w.wakeUp(stroll: false); out("BEATS woke")
                case "pure":
                    let l = BodyLease(cue: 1, kind: .gesture, startedAt: 100, peakAt: 100.4, endsAt: 101)
                    func f(_ v: Double) -> String { String(format: "%.2f", v) }
                    out("BEATS pure peak=\(f(BeatPlan.delay(.peak(fallback: 9), now: 100, lease: l))) end=\(f(BeatPlan.delay(.end(fallback: 9), now: 100, lease: l))) noLease=\(f(BeatPlan.delay(.peak(fallback: 0.15), now: 100, lease: nil))) over=\(f(BeatPlan.delay(.offset(99), now: 100, lease: nil))) neg=\(f(BeatPlan.delay(.offset(-3), now: 100, lease: nil))) ended=\(f(BeatPlan.delay(.end(fallback: 0.7), now: 102, lease: l))) late=\(BeatPlan.isLate(due: 10, fired: 11.5)) onTime=\(BeatPlan.isLate(due: 10, fired: 10.4))")
                case "emote":   // a delayed bubble is a beat; with the body gone it never shows
                    w.removeBadge(); w.emote(Bubble.heartArt, delay: 0.6); out("BEATS emote pending=\(w.beatsPending) badge=\(w.badge != nil)")
                default: out("BEATS ?")
                }
            case "bench":   // "bench layout|should|cover|space [n]": milliseconds per call of the pieces of a layout
                let n = Int(arg.split(separator: " ").last ?? "") ?? 50, w = walker!
                let what = arg.split(separator: " ").first.map(String.init) ?? "layout"
                guard let screen = NSScreen.screens.first else { out("BENCH nobar"); break }
                let t0 = CACurrentMediaTime()
                for _ in 0..<n {
                    switch what {
                    case "should": _ = w.shouldShow(on: screen)
                    case "cover": _ = w.fullscreenWindowCovers(screen)
                    default: w.layout()
                    }
                }
                out("BENCH \(what) n=\(n) ms_each=\(String(format: "%.3f", (CACurrentMediaTime() - t0) * 1000 / Double(n)))")
            case "sizecheck": out("SIZECHECK bad=\(sizeCheck("cmd"))")
            case "status": out("STATUS \(statusText())")
            case "stayawake": walker.stayAwakeLook = arg == "on"; out("STAYAWAKE \(walker.selfTestInfo)")   // the bubble only: "stayawake on|off"
            case "cover":   // inject a fake album cover (no network): "cover on" / "cover off"
                if arg == "on", let n = Bubble.noteSingleArt, let g = Bubble.art(Bubble.heart)?.glyph { walker.setCover(BubbleArt(frame: n.frame, glyph: g)) } else { walker.setCover(nil) }
                out("COVER \(walker.selfTestInfo)")
            case "musicstyle":   // "musicstyle coverpop"
                if arg == "coverpop", let n = Bubble.noteSingleArt, let g = Bubble.art(Bubble.heart)?.glyph { walker.coverPop(BubbleArt(frame: n.frame, glyph: g)) }
                out("MUSICSTYLE \(walker.selfTestInfo)")
            case "build":   // "build start swift 7" / "build pass swift 7" / "build fail xcode 7" / "build reset"
                let p = arg.split(separator: " ").map(String.init)
                handleBuild(p.first ?? "", tool: BuildTool(name: p.count > 1 ? p[1] : "other"), id: p.count > 2 ? p[2] : "t")
                out("BUILD \(walker.selfTestInfo)")
            case "times":
                let t = arg.split(separator: " ").compactMap { Double($0) }
                if t.count == 2 { setNapTimes(start: t[0], end: t[1]); out("TIMES night=\(isNightNow)") }
            case "power":   // plugged charging percent
                let t = arg.split(separator: " ").compactMap { Int($0) }
                if t.count == 3 { handlePower(PowerInfo(hasBattery: true, plugged: t[0] == 1, charging: t[1] == 1, percent: t[2]), initial: false) }
                out("POWER factor=\(walker.speedFactor) badge=\(walker.selfTestInfo.contains("badge=true")) anyBadge=\(walker.selfTestInfo.contains("anyBadge=true"))")
            case "initialpower":
                let t = arg.split(separator: " ").compactMap { Int($0) }
                if t.count == 3 { handlePower(PowerInfo(hasBattery: true, plugged: t[0] == 1, charging: t[1] == 1, percent: t[2]), initial: true) }
                out("POWER factor=\(walker.speedFactor)")
            case "use":
                useSprite(arg)
                out("USE requested \(arg)")
            case "load":
                let s = loadSprite(path: arg, scale: 2, height: 48)
                out("LOAD frames=\(s?.frames.count ?? -1) delays=\(s?.delays.map { String(format: "%.2f", $0) }.joined(separator: ",") ?? "")")
            case "groups":
                out("GROUPS \(spriteGroups().map { "\($0.name):\($0.files.count)" }.joined(separator: ","))")
            case "open":   // what opening the panel does to the sprite
                panelWillOpen(); panelDidShow(); panelDidClose()   // the hop and "!" come once the popover is up
                out("OPEN \(walker.selfTestInfo)")
            case "bubbleoffset":
                walker.bubbleDX = CGFloat(Double(arg) ?? 0); walker.bubblesMoved()
                out("BUBBLEOFFSET \(walker.bubbleDX)")
            case "url":
                if let u = URL(string: arg) { application(NSApp, open: [u]) }
                out("URL \(arg)")
            case "claudettl":   // shorten the expiry so the test does not wait minutes
                let t = arg.split(separator: " ").compactMap { Double($0) }
                if t.count == 2 { claudeWorkingTTL = t[0]; claudeWaitingTTL = t[1] }
                out("TTL \(claudeWorkingTTL) \(claudeWaitingTTL)")
            case "stress":   // hammer the effect layers, then report layer count and memory (a leak shows as growth)
                let n = Int(arg) ?? 200
                let wanderBefore = walker.wander
                walker.setClaude(.none); walker.setMusic(false); walker.layout()
                let layersBefore = walker.selfTestLayerCount, memBefore = footprint()
                for i in 0..<n {
                    walker.setClaude([.working, .waiting, .done, .none][i % 4]); walker.setMusic(i % 3 == 0)
                    walker.wander = i % 2 == 0; walker.restartWalk(); walker.layout()
                }
                walker.setClaude(.none); walker.setMusic(false); walker.wander = wanderBefore; walker.restartWalk(); walker.layout()
                out(String(format: "STRESS n=%d layers %d -> %d, memory %.1f -> %.1f MB", n, layersBefore, walker.selfTestLayerCount, memBefore, footprint()))
            case "menustress":   // build and drop the settings panel N times (as opening and closing it does) and report memory
                let n = Int(arg) ?? 20
                let before = footprint()
                var firstOpen = before
                for i in 0..<n {
                    autoreleasepool {
                        panelWillOpen()
                        let v = PanelView(app: self)
                        for t in 0..<v.tabs.count { v.select(t, animated: false); v.frame.size = v.preferredSize; v.layoutSubtreeIfNeeded() }   // what showing the tabs costs
                        if i == 0 { firstOpen = footprint() }
                        panelDidClose()
                    }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                }
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                out(String(format: "MENUSTRESS n=%d glass=%@ memory %.1f -> %.1f after first open -> %.1f after %d opens", n,
                           (UserDefaults.standard.object(forKey: "glassSwitches") as? Bool ?? true) ? "on" : "off", before, firstOpen, footprint(), n))
            case "spritestress":   // load every sprite in turn (as swapping does) and report memory
                let files = spriteFiles()
                let before = footprint()
                var worst: [String] = []
                for f in files {
                    let m0 = footprint()
                    var frames = 0
                    autoreleasepool { if let sp = loadSprite(path: f.path, scale: scale) { frames = sp.frames.count; walker.setSprite(sp) } }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                    let d = footprint() - m0
                    if d > 2.5 { worst.append(String(format: "%@ +%.1fMB (%d frames, size %.0f)", f.deletingPathExtension().lastPathComponent, d, frames, spriteHeight)) }
                }
                out("SPRITEDETAIL scale=\(scale) " + (worst.isEmpty ? "none over 2.5 MB" : worst.joined(separator: "; ")))
                reloadSprite()
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                out(String(format: "SPRITESTRESS %d sprites: memory %.1f -> %.1f MB", files.count, before, footprint()))
            case "autosync": autoSync = arg == "on"; defaults.set(autoSync, forKey: "autoSync"); out("AUTOSYNC \(autoSync)")
            case "notchbed": setNotchBed(arg == "on"); out("NOTCHBED \(arg)")
            case "haptics":   // "haptics clear" empties the log; the answer lists the taps played since
                if arg == "clear" { Haptics.log = [] }
                out("HAPTICS [\(Haptics.log.joined(separator: ","))]")
            case "sun": out("SUN \(walker.selfTestSun([7, 9, 12, 15, 17, 23]))")
            case "meeting": setMeeting(arg == "on"); out("MEETING \(arg)")
            case "reset": resetSettingsNow(); setNotchBed(false); out("RESET")   // the harness keeps the notch bed off except in its own section
            case "offline": offlineWatcher.set(arg == "on"); out("OFFLINE \(arg)")
            case "focus":   // focus <seconds> <break seconds>: one "minute" of the timer is one second here
                let t = arg.split(separator: " ").compactMap { Double($0) }
                if t.count == 2 { focusUnit = 1; focusMinutes = t[0]; breakMinutes = t[1]; startFocus() }
                out("FOCUS \(focusPhase)")
            case "focusstop": stopFocus(); out("FOCUSSTOP")
            case "calendar":   // calendar <seconds until it starts> <title>: a fake event, heads-up 2 s before
                let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
                if parts.count == 2, let secs = Double(parts[0]) {
                    calendar.testEvents = [CalendarHeadsUp.Upcoming(id: "t\(Date().timeIntervalSince1970)", title: parts[1], start: Date().addingTimeInterval(secs))]
                    reactCalendar = true; calendar.lead = 2
                    calendar.start { _ in }
                    calendar.reschedule()
                }
                out("CALENDAR \(arg)")
            case "pair":   // pair <bundle id> <sprite name>
                let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
                if parts.count == 2, let f = spriteGroups().flatMap(\.files).first(where: { $0.deletingPathExtension().lastPathComponent == parts[1] }) { setPairing(parts[0], f.path) }
                out("PAIR \(pairings.count)")
            case "wardrobe": setWardrobe(arg == "on"); out("WARDROBE \(arg)")
            case "frontapp": lastApp = (arg, arg); wardrobeActivate(arg); out("FRONTAPP \(arg)")
            case "menuimage":   // (WW_RENDER_FILTER=<franchise> picks the picker's franchise, WW_RENDER_BUDDY=<sprite path> the buddy in use) render every tab of the panel, light and dark, to <arg>-<tab>-<light|dark>.png
                panelFilter = ProcessInfo.processInfo.environment["WW_RENDER_FILTER"].flatMap { $0.isEmpty ? nil : $0 }
                if let b = ProcessInfo.processInfo.environment["WW_RENDER_BUDDY"], !b.isEmpty { spritePath = b }
                for dark in [false] {   // the panel is a fixed light look now, so one pass
                    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    let v = PanelView(app: self)
                    for i in -2..<v.tabs.count {   // -2 = the home screen with the buddy picker open, -1 = the home screen
                        if i == -2 { v.select(-1, animated: false); v.setPicker(open: true) } else { if i == -1 { v.setPicker(open: false) }; v.select(i, animated: false) }
                        v.frame.size = v.preferredSize
                        let win = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
                        win.appearance = NSApp.appearance
                        win.backgroundColor = .clear; win.isOpaque = false
                        win.contentView = v
                        v.layoutSubtreeIfNeeded()
                        v.displayIfNeeded()
                        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                        v.cacheDisplay(in: v.bounds, to: rep)
                        // The popover supplies its own backdrop; the offscreen render needs one.
                        let shot = NSImage(size: v.bounds.size)
                        shot.lockFocus()
                        (dark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill(); NSRect(origin: .zero, size: v.bounds.size).fill()
                        rep.draw(in: NSRect(origin: .zero, size: v.bounds.size))
                        shot.unlockFocus()
                        if let png = NSBitmapImageRep(data: shot.tiffRepresentation!)?.representation(using: .png, properties: [:]) {
                            let tab = (i == -2 ? "picker" : v.currentTitle).lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "&", with: "and")
                            try? png.write(to: URL(fileURLWithPath: "\(arg)-\(tab)-\(dark ? "dark" : "light").png"))
                        }
                    }
                }
                NSApp.appearance = nil
                out("MENUIMAGE \(arg)")
            case "wake": wakeSprite(); out("WAKE")
            default: out("UNKNOWN \(words.first ?? "")")
            }
        }
        src.resume()
        selfTestSource = src
        out("READY")
    }
}

extension AppDelegate {
    /// What Sync predicts for one animation, measured against the walk's hand-over picture: the body centre and feet error of the first picture, in the
    /// animation's art pixels (the canvas width / height of the walk's file). nil when something cannot be measured.
    func smartError(_ path: String, _ key: String, look: [Double], walkLook: [Double]?) -> (body: Double, feet: Double)? {
        func face(_ k: String) -> Int { (variantLooks(for: path)[k]?.count ?? 0) > 5 ? Int(variantLooks(for: path)[k]![5]) : (k == "walk" ? walkRow(for: path) : startRow(path, k)) }
        guard let wa = shownArt(of: path, "walk", face: face("walk")), let va = shownArt(of: path, key, face: face(key)) else { return nil }
        let link = key == "walk" ? nil : smartLink(path, key)   // the walk is its own reference: no hand-over picture
        guard let w0 = LookSolver.measure(file: wa.file, mirror: wa.mirror) else { return nil }
        let w = link.flatMap { $0.enter < w0.frameCount ? LookSolver.measure(file: wa.file, mirror: wa.mirror, frame: $0.enter) : nil }
        guard let v = LookSolver.measure(file: va.file, mirror: va.mirror) else { return nil }
        let wl = walkLook ?? [Double(spriteHeight), Double(spriteOffset)]
        let wSize = wl[0], wOff = wl[1], wShift = wl.count > 7 ? wl[7] : 0
        let wBody = (w?.firstBodyX ?? w0.bodyX), wGround = (w?.firstGroundY ?? w0.groundY)
        let wx = (wBody - 0.5 + wShift) * wSize * w0.aspect, vx = (v.firstBodyX - 0.5 + (look.count > 7 ? look[7] : 0)) * look[0] * v.aspect
        let wy = wOff + wGround * wSize, vy = look[1] + v.firstGroundY * look[0]
        let canvasH = CGImageSourceCreateWithURL(URL(fileURLWithPath: wa.file) as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyPixelHeight] as? Double ?? 100
        let artPx = canvasH / wSize   // art pixels per point at the walk's size
        return (abs(vx - wx) * artPx, abs(vy - wy) * artPx)
    }
}

extension AppDelegate {
    /// `hRatio=` (the first picture's drawn height against the walk's hand-over picture, 1 = same body size), `drawnH=` and `walkH=` (points) for the smartsync line.
    func smartExtra(_ path: String, _ key: String, _ look: [Double]) -> String {
        func face(_ k: String) -> Int { (variantLooks(for: path)[k]?.count ?? 0) > 5 ? Int(variantLooks(for: path)[k]![5]) : (k == "walk" ? walkRow(for: path) : startRow(path, k)) }
        guard let va = shownArt(of: path, key, face: face(key)), let v = LookSolver.measure(file: va.file, mirror: va.mirror), let wa = shownArt(of: path, "walk", face: face("walk")), let w0 = LookSolver.measure(file: wa.file, mirror: wa.mirror) else { return "" }
        let wl = variantLooks(for: path)["walk"] ?? [Double(spriteHeight), Double(spriteOffset)]
        let w = smartLink(path, key).flatMap { $0.enter < w0.frameCount ? LookSolver.measure(file: wa.file, mirror: wa.mirror, frame: $0.enter) : nil } ?? w0
        let vH = look[0] * (v.firstTop - v.firstGroundY), wH = wl[0] * (w.firstTop - w.firstGroundY)
        return String(format: "hRatio=%.3f drawnH=%.1f walkH=%.1f", wH > 0 ? vH / wH : 0, vH, wH)
    }
}
#endif
