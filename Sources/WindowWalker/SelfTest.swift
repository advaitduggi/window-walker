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
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [self] in
            let words = ((try? String(contentsOfFile: dir + "/cmd.txt", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 1).map(String.init)
            let arg = words.count > 1 ? words[1] : ""
            func rows() -> [SwitchRowView] { statusItem.menu.map { menuNeedsUpdate($0); return $0.items.compactMap { $0.view as? SwitchRowView } } ?? [] }
            switch words.first ?? "" {
            case "state":
                out("STATE \(walker.selfTestInfo) icon=\(iconState) enabled=\(enabled) napEnabled=\(napEnabled) locked=\(locked) night=\(isNightNow) "
                    + "reactMusic=\(reactMusic) reactBattery=\(reactBattery) reactLock=\(reactLock) reactCurious=\(reactCurious) reactClaude=\(reactClaude) claudeSessions=\(claudeSessions.count) sprite=\((spritePath ?? "-") as NSString)")
            case "click":
                guard let r = rows().first(where: { $0.accessibilityLabel() == arg }) else { out("CLICK \(arg) no such row"); return }
                let ev = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
                r.mouseUp(with: ev)
                out("CLICK \(arg) row=\(r.isOn)")
            case "rows":
                out("ROWS " + rows().map { "\($0.accessibilityLabel() ?? "?")=\($0.isOn)" }.joined(separator: ", "))
            case "menu":
                guard let m = statusItem.menu else { return }
                menuNeedsUpdate(m)
                out("MENU " + m.items.map { $0.isSeparatorItem ? "-" : ($0.view is SliderRowView ? "[slider]" : ($0.view is SwitchRowView ? "[switch]" : ($0.view is GroupHeaderView ? "[group]" : $0.title))) }.joined(separator: "|"))
            case "times":
                let t = arg.split(separator: " ").compactMap { Double($0) }
                if t.count == 2 { setNapTimes(start: t[0], end: t[1]); out("TIMES night=\(isNightNow)") }
            case "power":   // plugged charging percent
                let t = arg.split(separator: " ").compactMap { Int($0) }
                if t.count == 3 { handlePower(PowerInfo(hasBattery: true, plugged: t[0] == 1, charging: t[1] == 1, percent: t[2]), initial: false) }
                out("POWER factor=\(walker.speedFactor) badge=\(walker.selfTestInfo.contains("badge=true"))")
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
            case "open":   // what opening the menu does to the sprite
                if let m = statusItem.menu { menuWillOpen(m); menuDidClose(m) }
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
            case "menustress":   // open and close the menu N times (as a user would) and report memory
                let n = Int(arg) ?? 20
                guard let m = statusItem.menu else { return }
                let before = footprint()
                var firstOpen = before
                for i in 0..<n {
                    autoreleasepool {   // a user opens the menu on separate run-loop turns, so autoreleased objects are freed in between
                        menuNeedsUpdate(m); menuWillOpen(m)
                        for item in m.items { _ = item.view?.fittingSize; item.view?.layoutSubtreeIfNeeded() }   // what showing the rows costs
                        if i == 0 { firstOpen = footprint() }
                        menuDidClose(m)
                        m.removeAllItems()
                    }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.35))   // lets menuDidClose's delayed cleanup run, as it does for real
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
