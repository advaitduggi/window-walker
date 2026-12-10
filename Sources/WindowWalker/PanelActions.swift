import AppKit
import Darwin

/// What the panel's header can do for you: the status line as a link, and the pin star.
extension AppDelegate {
    /// What clicking the status line does right now, or nil when it is only text.
    func statusAction() -> (() -> Void)? {
        if !enabled { return nil }
        if meeting { return { [weak self] in self?.openCalendarApp() } }
        switch walker.claude {
        case .working, .waiting, .done:
            guard let app = claudeHostApplication() else { return nil }
            return { app.activate(options: [.activateIgnoringOtherApps]) }
        case .none: break
        }
        if walker.buildTool != nil || newestTaskText != nil || focusPhase == .focusing || walker.asleep { return nil }
        if let u = upcoming, u.start > Date() { return { [weak self] in self?.openCalendarApp() } }
        if offline && reactOffline { return { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!) } }
        return nil
    }

    private func openCalendarApp() {
        panel.close()
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
    }

    /// The terminal or app that runs the newest live Claude Code session: walk the session's parent processes to the first regular app.
    func claudeHostApplication() -> NSRunningApplication? {
        for pid in claudeWatcher.livePids() {
            var cur = pid_t(pid), hops = 0
            while cur > 1, hops < 14 {
                if let a = NSRunningApplication(processIdentifier: cur), a.activationPolicy == .regular { return a }
                var info = proc_bsdinfo()
                guard proc_pidinfo(cur, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) == Int32(MemoryLayout<proc_bsdinfo>.size) else { break }
                cur = pid_t(info.pbi_ppid); hops += 1
            }
        }
        return nil
    }

    var currentIsPinned: Bool { spritePath.map { quickSwaps.contains($0) } ?? false }
}
