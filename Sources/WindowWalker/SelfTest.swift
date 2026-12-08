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
        func out(_ s: String) {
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
            case "showpanel": panel.show(); out("SHOWPANEL shown=\(panel.isShown)")
            case "settings":   // "settings open|close|page <Title>|mood <state>|state": the full settings window with the preview stage
                let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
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
                            let fl = fitFlag(p, k)
                            return "\(k): size=\(String(format: "%.1f", v[0])) offset=\(String(format: "%.1f", v[1])) shift=\(String(format: "%.3f", v.count > 7 ? v[7] : 0)) shrunk=\(fl?.shrunk ?? false) lowered=\(fl?.lowered ?? false)"
                        }.joined(separator: " | ")
                        out("SMARTLOOKS n=\(one.count) idempotent=\(one == two) " + line)
                    } else if let p = spritePath { let n = syncSmartSettings(p); out("SMARTSYNC \(n) " + variantLooks(for: p).sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value[0])),\(Int($0.value[1]))" }.joined(separator: " ")) }
                case "frames": settingsWindow?.testFrames(parts.count > 1 ? String(parts[1]) : "open"); out(settingsWindow?.framesReport ?? "")
                case "numclick": out("NUMCLICK " + (settingsWindow?.testNumClick() ?? "nil"))
                case "step": settingsWindow?.testStep(parts.count > 1 ? (Int(parts[1]) ?? 1) : 1)
                case "snap": settingsWindow?.testSnapshot(parts.count > 1 ? parts[1] : "/tmp/stage.png")
                case "extra": settingsWindow?.testShowExtra(parts.count > 1 ? parts[1] : "Attack")
                case "face": let fv = parts.count > 1 ? (Int(parts[1]) ?? 7) : 7; settingsWindow?.testFace(fv)
                case "react": settingsWindow?.testReaction(Int(parts.count > 1 ? String(parts[1]) : "0") ?? 0)
                default: break
                }
                out("SETTINGS \(settingsWindow?.stateForTest ?? "closed") said=\(settingsWindow?.dialogueForTest ?? "")")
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
                    let r = LookSolver.resolve(walk: w, walkSize: 20, walkOffset: 3, walkShift: 0, art: h, barPt: 1000)
                    let drawnW = 20 * w.medianHeight, drawnH = r.size * h.medianHeight
                    let feetW = 3 + w.groundY * 20, feetH = r.offset + h.groundY * r.size
                    let centreW = (w.bodyX - 0.5) * 20 * w.aspect, centreH = (h.bodyX - 0.5 + r.shift) * r.size * h.aspect
                    var report = "SOLVER height=\(abs(drawnW - drawnH) < 0.5) feet=\(abs(feetW - feetH) < 0.5) centre=\(abs(centreW - centreH) < 0.5) size=\(String(format: "%.1f", r.size)) off=\(String(format: "%.1f", r.offset)) shift=\(String(format: "%.3f", r.shift))"
                    // a tall variation: lowered first, then shrunk, never below the smallest size
                    var tall = h; tall.topMedian = 1; tall.groundY = 0
                    let lowered = LookSolver.barFit(size: 60, offset: 0, art: tall, barPt: 58.5)
                    let both = LookSolver.barFit(size: 160, offset: 0, art: tall, barPt: 20)
                    let tiny = LookSolver.barFit(size: 20, offset: 0, art: tall, barPt: 5)
                    report += " BARFIT lowered=\(lowered.lowered && !lowered.shrunk && lowered.offset < 0) shrunk=\(both.shrunk && both.lowered && both.size < 160) floor=\(tiny.size >= sizeRange.lowerBound) fits=\(both.offset + both.size <= 20.5)"
                    out(report)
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
            case "copylook":   // "copylook <name>": copies fake looks for walk / cheer / x:Nope to that buddy and prints what it now has
                let target = spriteGroups().flatMap { $0.files }.first { spriteDisplayName($0.path) == arg }?.path ?? ""
                let n = copyLooks(["walk": AppDelegate.CopyLook(size: 40, offset: 0, dx: 0.1, bx: -20, by: 2, bs: 1, flip: false, face: 1), "cheer": AppDelegate.CopyLook(size: 40, offset: 1, dx: 0, bx: 25, by: 0, bs: 1, flip: false, speed: 2, face: 7), "x:Nope": AppDelegate.CopyLook(size: 99, offset: 9, dx: 0, bx: 0, by: 0, bs: 1, flip: false)], from: spritePath ?? "", barHeight: 38, to: [target])
                let v = variantLooks(for: target)
                out("BOUNDS groudon=\(firstFrameBounds(spritePath ?? "").map { "\($0.top),\($0.bottom)" } ?? "-") target=\(firstFrameBounds(target).map { "\($0.top),\($0.bottom)" } ?? "-")")
                out("COPYLOOK n=\(n) walk=\(v["walk"]?.prefix(2).map { String(format: "%.1f", $0) } ?? []) cheer=\(v["cheer"]?.prefix(2).map { String(format: "%.1f", $0) } ?? []) bubble=\(v["walk"].map { String(format: "%.0f,%.0f,%.1f,%.0f", $0[2], $0[3], $0[4], $0[6]) } ?? "-") faces=\(v["walk"]?[5] ?? -1)/\(v["cheer"]?[5] ?? -1) walkFaces=\((defaults.dictionary(forKey: "walkFaces") as? [String: Int])?[target] ?? -1) speeds=\(animationSpeeds(for: target)) nope=\(v["x:Nope"] != nil) base=\(Int(storedSettings(for: target)?.size ?? -1)) keys=\(v.keys.sorted())")
            case "flair": walker.selfTestFlair { out("FLAIR \($0)") }
            case "groupsprof":
                let t0 = CFAbsoluteTimeGetCurrent(); let g = spriteGroups(); let t1 = CFAbsoluteTimeGetCurrent(); _ = spriteGroups(); let t2 = CFAbsoluteTimeGetCurrent()
                out("GROUPSPROF groups=\(g.count) buddies=\(g.reduce(0) { $0 + $1.files.count }) first=\(Int((t1 - t0) * 1000))ms second=\(Int((t2 - t1) * 1000))ms")
            case "fakeball": testFakeBall = arg == "on"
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
            case "game":   // "game [runner|flappy] start|jump|quit|state|menu": the menu bar games (key presses are injected; the focus / hotkey path is not exercised)
                var parts = arg.split(separator: " ").map(String.init)
                let flappy = parts.first == "flappy"
                if parts.first == "runner" || flappy { parts.removeFirst() }
                let a = parts.first ?? "state"
                if a == "start" { if flappy { startFlappy() } else { startGame() } }
                if a == "jump" { if flappy { FlappyGame.current?.selfTestKey(1) } else { RunnerGame.current?.selfTestKey(1) } }
                if a == "quit" { MiniGame.stopAll() }
                out("GAME open=\(MiniGame.active) holding=\(walker.gameHolding) walkerVisible=\(walker.window.isVisible) \(RunnerGame.current?.selfTestInfo ?? "") \(FlappyGame.current?.selfTestInfo ?? "") titles=\(MiniGame.allCases.map(\.title).joined(separator: ","))")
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
            case "status": out("STATUS \(statusText())")
            case "cover":   // inject a fake album cover (no network): "cover on" / "cover off"
                if arg == "on", let n = Bubble.noteSingleArt, let g = Bubble.art(Bubble.heart)?.glyph { walker.setCover(BubbleArt(frame: n.frame, glyph: g)) } else { walker.setCover(nil) }
                out("COVER \(walker.selfTestInfo)")
            case "musicstyle":   // "musicstyle bubble|bob|pop|dance on|off", "musicstyle dancebreak"
                let p = arg.split(separator: " ").map(String.init), on = p.last == "on"
                switch p.first ?? "" {
                case "bubble": setMusicBubble(on)
                case "bob": setMusicBob(on)
                case "pop": setMusicCoverPop(on)
                case "dance": setMusicDance(on)
                case "dancebreak": walker.danceBreak()
                case "coverpop": if let n = Bubble.noteSingleArt, let g = Bubble.art(Bubble.heart)?.glyph { walker.coverPop(BubbleArt(frame: n.frame, glyph: g)) }
                default: break
                }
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
                panelWillOpen(); panelDidClose()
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
                        if i == -2 { v.setPicker(open: true); v.select(-1, animated: false) } else { if i == -1 { v.setPicker(open: false) }; v.select(i, animated: false) }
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
#endif
