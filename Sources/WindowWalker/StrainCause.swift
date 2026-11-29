import AppKit

/// Why the Mac is hot or short of memory. The sprite's glow says *that* something is wrong; this says *what*: one process
/// snapshot (`ps`, run once, off the main thread) taken only when a heat or memory event fires, or when the panel opens while
/// the Mac is strained. Nothing is polled. Helper processes are added up under the app that owns them (Chrome's twenty helpers
/// become "Google Chrome"). The panel shows it on the home screen with a Quit button; the hero's status line names it.
struct StrainCause: Equatable {
    enum Kind { case cpu, memory }
    let kind: Kind
    let name: String
    let cpu: Double        // percent of one core, summed over everything the app runs
    let memoryMB: Int
    let appPid: Int32?     // the regular app to quit, or nil for a system process / command-line tool

    var canQuit: Bool { appPid != nil }

    /// "3 cores" / "1.5 cores" / "2.4 GB" / "800 MB".
    var amount: String {
        switch kind {
        case .cpu:
            let cores = cpu / 100
            let whole = max(cores.rounded(), 1)
            if cores >= 9.5 || abs(cores - whole) < 0.15 { return whole == 1 ? "1 core" : "\(Int(whole)) cores" }
            return String(format: "%.1f cores", cores)
        case .memory:
            return memoryMB >= 1024 ? String(format: "%.1f GB", Double(memoryMB) / 1024) : "\(memoryMB) MB"
        }
    }
    /// The hero card's status line.
    var status: String { "\(kind == .cpu ? "Hot" : "Low memory") · \(name) · \(amount)" }
    /// The sentence on the home screen.
    var sentence: String {
        switch kind {
        case .cpu: return "Your Mac is running hot. \(name) is using \(amount) of CPU."
        case .memory: return "Your Mac is short of memory. \(name) is holding \(amount)."
        }
    }
}

enum ProcessSnapshot {
    struct Row: Equatable { let pid: Int32, ppid: Int32, cpu: Double, rssKB: Int, name: String }

    /// Parses `ps -axco pid=,ppid=,pcpu=,rss=,comm=` (the command name is the rest of the line, spaces included).
    static func parse(_ text: String) -> [Row] {
        text.split(separator: "\n").compactMap { line in
            let p = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard p.count == 5, let pid = Int32(p[0]), let ppid = Int32(p[1]), let cpu = Double(p[2]), let rss = Int(p[3]) else { return nil }
            return Row(pid: pid, ppid: ppid, cpu: cpu, rssKB: rss, name: String(p[4]).trimmingCharacters(in: .whitespaces))
        }
    }

    /// The owner of a process: the name to show and the pid of the regular app to quit (nil if it is not an app).
    typealias Owner = (_ pid: Int32) -> (name: String, appPid: Int32?)?

    /// The heaviest app (or tool) for `kind`, or nil if nothing stands out (under half a core / under 500 MB).
    static func culprit(_ rows: [Row], kind: StrainCause.Kind, owner: Owner) -> StrainCause? {
        let ignored: Set<String> = ["kernel_task", "ps", "WindowWalker"]   // kernel_task is the heat's own brake, not its cause
        struct Total { var cpu = 0.0, rss = 0; var appPid: Int32? }
        var totals: [String: Total] = [:]
        for r in rows where !ignored.contains(r.name) {
            let o = owner(r.pid) ?? (name: r.name, appPid: nil)
            var t = totals[o.name] ?? Total(appPid: o.appPid)
            t.cpu += r.cpu; t.rss += r.rssKB
            totals[o.name] = t
        }
        let best = totals.max { kind == .cpu ? $0.value.cpu < $1.value.cpu : $0.value.rss < $1.value.rss }
        guard let (name, t) = best else { return nil }
        guard kind == .cpu ? t.cpu >= 50 : t.rss >= 500 * 1024 else { return nil }
        return StrainCause(kind: kind, name: name, cpu: t.cpu, memoryMB: t.rss / 1024, appPid: t.appPid)
    }

    /// One `ps`, off the main thread; the completion runs on the main queue.
    static func read(_ done: @escaping ([Row]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-axco", "pid=,ppid=,pcpu=,rss=,comm="]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            var rows: [Row] = []
            if (try? p.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()   // read before waiting, so a full pipe cannot block it
                p.waitUntilExit()
                rows = parse(String(decoding: data, as: UTF8.self))
            }
            DispatchQueue.main.async { done(rows) }
        }
    }
}

extension AppDelegate {
    /// True while the Mac is hot or short of memory and the Overheating & memory reaction is on.
    var strainActive: Bool {
        reactStrain && (strain.thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue || strain.memory != .normal)
    }

    /// Looks up the app a process belongs to by walking its parents until a regular app is found.
    func processOwner(_ rows: [ProcessSnapshot.Row]) -> ProcessSnapshot.Owner {
        let parent = Dictionary(rows.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
        var cache: [Int32: (name: String, appPid: Int32?)] = [:]
        var none = Set<Int32>()
        return { pid in
            if let c = cache[pid] { return c }
            if none.contains(pid) { return nil }
            var cur = pid, hops = 0
            while cur > 1, hops < 12 {
                if let app = NSRunningApplication(processIdentifier: cur), app.activationPolicy == .regular, let n = app.localizedName {
                    let found = (name: n, appPid: Optional(cur))
                    cache[pid] = found
                    return found
                }
                guard let up = parent[cur] else { break }
                cur = up; hops += 1
            }
            none.insert(pid)
            return nil
        }
    }

    /// Finds the cause of the current strain (at most every 10 s unless forced). Clears it when the Mac is fine again.
    func scanStrainCause(force: Bool = false) {
        guard strainActive else {
            if strainCause != nil { strainCause = nil; refresh(); panel.refreshLive() }
            return
        }
        guard force || Date().timeIntervalSince(lastCauseScan) > 10 else { return }
        #if SELFTEST
        if !force { return }   // the test copy must not read this Mac's real memory / process state
        #endif
        lastCauseScan = Date()
        let kind: StrainCause.Kind = strain.thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? .cpu : .memory
        ProcessSnapshot.read { [weak self] rows in
            guard let self, self.strainActive else { return }
            let cause = ProcessSnapshot.culprit(rows, kind: kind, owner: self.processOwner(rows))
            guard cause != self.strainCause else { return }
            self.strainCause = cause
            self.refresh()
            self.panel.refreshLive()
        }
    }

    /// Asks the app to quit like ⌘Q (after a confirmation), so it may still offer to save.
    func quitCauseApp() {
        guard let c = strainCause, let pid = c.appPid, let app = NSRunningApplication(processIdentifier: pid) else { return }
        let alert = NSAlert()
        alert.messageText = "Quit \(c.name)?"
        alert.informativeText = "\(c.name) will be asked to quit, like pressing ⌘Q. It may ask you to save your work first."
        alert.addButton(withTitle: "Quit \(c.name)")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { app.terminate() }
    }
}
