import AppKit
import Darwin
import IOKit.ps

/// Live system numbers (CPU, memory, network speed) for the menu's metrics card. One sample a second (a few cheap kernel calls) keeps the
/// last minute of history while the tray is open; nothing is sampled while it is closed.
final class SystemSampler {
    private(set) var cpu: [Double] = [], ram: [Double] = []
    private(set) var down = 0.0, up = 0.0          // Mbps
    private var lastTicks: (used: UInt64, total: UInt64)?
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?
    static let keep = 60
    let totalRAM = Double(ProcessInfo.processInfo.physicalMemory)
    private(set) var usedRAM = 0.0

    /// `seconds` is how long the sample stands for (1 while the menu is open, longer while it is closed): the chart advances one column per second
    /// either way, so a slower sample is spread over the seconds it covers and the charts stay full and in step.
    func sample(seconds: Int = 1) {
        let n = max(seconds, 1)
        if let c = cpuFraction() { for _ in 0..<n { push(&cpu, c) } }
        usedRAM = memoryUsed()
        for _ in 0..<n { push(&ram, min(usedRAM / totalRAM, 1)) }
        networkSpeed()
    }

    /// After a rest (locked, display off, screen saver) the first CPU reading would average the whole gap: forget the previous counters, so the first sample only primes them.
    func prime() { lastTicks = nil; lastNet = nil; cpu = []; ram = [] }

    private func push(_ a: inout [Double], _ v: Double) { a.append(v); if a.count > Self.keep { a.removeFirst(a.count - Self.keep) } }

    private func cpuFraction() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        let user = UInt64(t.0), sys = UInt64(t.1), idle = UInt64(t.2), nice = UInt64(t.3)
        let used = user + sys + nice, total = used + idle
        defer { lastTicks = (used, total) }
        guard let l = lastTicks, total > l.total else { return nil }   // the first sample has nothing to compare with: no point yet
        return Double(used - l.used) / Double(total - l.total)
    }

    private func memoryUsed() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return usedRAM }
        let page = Double(vm_kernel_page_size)
        return (Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
    }

    private func networkSpeed() {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return }
        defer { freeifaddrs(ifa) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let name = String(cString: cur.pointee.ifa_name)
            if cur.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), name.hasPrefix("en"), let d = cur.pointee.ifa_data {
                let data = d.assumingMemoryBound(to: if_data.self).pointee
                rx += UInt64(data.ifi_ibytes); tx += UInt64(data.ifi_obytes)
            }
            p = cur.pointee.ifa_next
        }
        let now = Date()
        defer { lastNet = (rx, tx, now) }
        guard let l = lastNet else { return }
        let dt = now.timeIntervalSince(l.at)
        guard dt > 0.2 else { return }
        // The kernel's 32-bit counters wrap; a wrapped sample just reads as a small number for one second.
        let dr = rx >= l.rx ? rx - l.rx : 0, dtx = tx >= l.tx ? tx - l.tx : 0
        down = Double(dr) * 8 / 1e6 / dt
        up = Double(dtx) * 8 / 1e6 / dt
    }

    /// This Mac's address on the local network (no request is made; a public address would need an online lookup).
    static func localIP() -> String {
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return "Unavailable" }
        defer { freeifaddrs(ifa) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            if cur.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET), String(cString: cur.pointee.ifa_name).hasPrefix("en"),
               let addr = cur.pointee.ifa_addr {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 { return String(cString: host) }
            }
            p = cur.pointee.ifa_next
        }
        return "Unavailable"
    }
}
/// The System card: a collapsible header (`SYSTEM`, a chevron; the state is remembered as `panelSystemOpen`), two tiles for CPU and memory (a percentage or
/// used / total, a thin bar and a sparkline), one line for the network and one for the battery. Click CPU or RAM to open Activity Monitor; click the network
/// line to copy the local address (offline, it opens Network settings). Drawn in one pass (a flipped view, top-down coordinates). Collapsed, it is one line
/// high and draws nothing (the app's `metricsTick` is cleared).
final class MetricsView: NSView {
    private unowned let app: AppDelegate
    private var sampler: SystemSampler { app.sampler }
    private let hasBattery: Bool
    override var isFlipped: Bool { true }
    static let headerH: CGFloat = 34
    private let tileH: CGFloat = 62, lineH: CGFloat = 26
    var isOpen: Bool
    var onResize: (() -> Void)?
    private var hoverRegion: Region? { didSet { if hoverRegion != oldValue { needsDisplay = true } } }
    private enum Region: Equatable { case header, cpu, ram, network, battery }
    private let toast = QuickToast()
    private var toastWork: DispatchWorkItem?

    var preferredHeight: CGFloat { isOpen ? Self.headerH + tileH + 8 + lineH + (hasBattery ? 4 + lineH : 0) + 12 : Self.headerH }

    init(app: AppDelegate, width: CGFloat) {
        self.app = app
        hasBattery = Reactions.readPower().hasBattery
        isOpen = stored(UserDefaults.standard.object(forKey: "panelSystemOpen"), 0...1, 1) >= 1
        super.init(frame: .zero)
        frame = NSRect(x: 0, y: 0, width: width, height: preferredHeight)
        autoresizingMask = [.width]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        toast.isHidden = true; addSubview(toast)
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("System")
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The app samples all the time (see `AppDelegate.startMetrics`), so the charts are full the moment the panel opens; this view only redraws
    /// when a sample arrives, and only while it is on screen and open.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        app.metricsTick = (window == nil || !isOpen) ? nil : { [weak self] in self?.needsDisplay = true }
    }
    deinit { if app.metricsTick != nil { app.metricsTick = nil } }

    // MARK: Regions

    private var cx: CGFloat { 12 }
    private var cw: CGFloat { bounds.width - 24 }
    private func tile(_ i: Int) -> NSRect { let w = (cw - 8) / 2; return NSRect(x: cx + CGFloat(i) * (w + 8), y: Self.headerH, width: w, height: tileH) }
    private var netRect: NSRect { NSRect(x: cx, y: Self.headerH + tileH + 8, width: cw, height: lineH) }
    private var batRect: NSRect { NSRect(x: cx, y: netRect.maxY + 4, width: cw, height: lineH) }
    private func region(at p: NSPoint) -> Region? {
        if p.y < Self.headerH { return .header }
        guard isOpen else { return nil }
        if tile(0).contains(p) { return .cpu }
        if tile(1).contains(p) { return .ram }
        if netRect.contains(p) { return .network }
        if hasBattery, batRect.contains(p) { return .battery }
        return nil
    }

    override func mouseMoved(with event: NSEvent) { hoverRegion = region(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hoverRegion = nil }
    override func resetCursorRects() {
        addCursorRect(NSRect(x: 0, y: 0, width: bounds.width, height: Self.headerH), cursor: .pointingHand)
        if isOpen { for r in [tile(0), tile(1), netRect] + (hasBattery ? [batRect] : []) { addCursorRect(r, cursor: .pointingHand) } }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch region(at: p) {
        case .header: toggle()
        case .cpu: openActivityMonitor(tab: 0)
        case .ram: openActivityMonitor(tab: 1)
        case .network: networkClicked()
        case .battery:
            app.panel.close()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
        case nil: break
        }
    }

    func toggle() {
        isOpen.toggle()
        UserDefaults.standard.set(isOpen ? 1 : 0, forKey: "panelSystemOpen")
        frame.size.height = preferredHeight
        app.metricsTick = (window == nil || !isOpen) ? nil : { [weak self] in self?.needsDisplay = true }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        onResize?()
    }

    /// Opens Activity Monitor on its CPU (0) or Memory (1) tab. It reads its last tab from `SelectedTab` at launch; when it is already running the
    /// tab is switched with Cmd-1 / Cmd-2 (needs the Automation permission; without it the window still opens, on whatever tab it had).
    private func openActivityMonitor(tab: Int) {
        app.panel.close()
        let id = "com.apple.ActivityMonitor"
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
        if running == nil { CFPreferencesSetAppValue("SelectedTab" as CFString, tab as CFNumber, id as CFString); CFPreferencesAppSynchronize(id as CFString) }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            guard running != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NSAppleScript(source: "tell application \"System Events\" to keystroke \"\(tab + 1)\" using command down")?.executeAndReturnError(nil)
            }
        }
    }

    private func networkClicked() {
        if app.offline {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!)
            return
        }
        let ip = SystemSampler.localIP()
        guard ip != "Unavailable" else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ip, forType: .string)
        toastWork?.cancel()
        toast.show(text: "Copied \(ip)", undo: nil)
        toast.frame = NSRect(x: cx, y: netRect.minY, width: cw, height: 24)
        toast.isHidden = false
        let w = DispatchWorkItem { [weak self] in self?.toast.isHidden = true }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }

    // MARK: Drawing helpers (all coordinates top-down)

    private let secondary = NSColor.black.withAlphaComponent(0.5)

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor = Theme.ink, mono: Bool = true) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }

    /// Text with its left edge (or right edge) at x, vertically centred on `midY`.
    private func put(_ a: NSAttributedString, x: CGFloat, midY: CGFloat, right: Bool = false) {
        let sz = a.size()
        a.draw(at: NSPoint(x: right ? x - sz.width : x, y: midY - sz.height / 2))
    }

    /// An SF Symbol of `size` points centred on (cx, midY).
    private func icon(_ name: String, _ color: NSColor, size: CGFloat, cx: CGFloat, midY: CGFloat, knockout: Bool = false) {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: knockout ? [.white, color] : [color]))) else { return }
        img.draw(in: NSRect(x: cx - img.size.width / 2, y: midY - img.size.height / 2, width: img.size.width, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func capsule(_ r: NSRect, _ color: NSColor) { color.setFill(); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill() }

    private func bar(x: CGFloat, y: CGFloat, w: CGFloat, fraction: Double, accent: NSColor, h: CGFloat = 5) {
        capsule(NSRect(x: x, y: y, width: w, height: h), NSColor.black.withAlphaComponent(0.08))
        capsule(NSRect(x: x, y: y, width: max(h, w * CGFloat(min(max(fraction, 0), 1))), height: h), accent.withAlphaComponent(0.9))
    }

    /// A sparkline: a gradient area and a thin line on an honest 0-100 % scale, the newest sample at the right edge.
    private func chart(_ r: NSRect, _ values: [Double], _ accent: NSColor) {
        let data = values.map { $0 * 100 }
        guard data.count > 1 else { return }
        let step = r.width / CGFloat(SystemSampler.keep - 1)
        let x0 = r.maxX - step * CGFloat(data.count - 1)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: r).addClip()
        let area = NSBezierPath(), line = NSBezierPath()
        area.move(to: NSPoint(x: x0, y: r.maxY))
        for (i, v) in data.enumerated() {
            let p = NSPoint(x: x0 + step * CGFloat(i), y: r.maxY - r.height * CGFloat(v / 100))
            area.line(to: p)
            if i == 0 { line.move(to: p) } else { line.line(to: p) }
        }
        area.line(to: NSPoint(x: r.maxX, y: r.maxY)); area.close()
        NSGradient(starting: accent.withAlphaComponent(0.25), ending: accent.withAlphaComponent(0.03))?.draw(in: area, angle: 90)
        accent.withAlphaComponent(0.8).setStroke(); line.lineWidth = 1.1; line.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func statTile(_ r: NSRect, hovered: Bool, symbol: String, title: String, value: String, fraction: Double, accent: NSColor, history: [Double]) {
        if hovered { NSColor.black.withAlphaComponent(0.05).setFill(); NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill() }   // the same dim as the network line
        icon(symbol, accent, size: 12, cx: r.minX + 16, midY: r.minY + 14)
        put(label(title, size: 12, weight: .semibold, mono: false), x: r.minX + 28, midY: r.minY + 14)
        put(label(value, size: 12, weight: .medium, color: secondary), x: r.maxX - 10, midY: r.minY + 14, right: true)
        bar(x: r.minX + 10, y: r.minY + 27, w: r.width - 20, fraction: fraction, accent: accent)
        chart(NSRect(x: r.minX + 10, y: r.minY + 37, width: r.width - 20, height: 18), history, accent)
    }

    override func draw(_ dirtyRect: NSRect) {
        // The home screen's content card is the outer card, so only its contents are drawn here.
        NSAttributedString(string: "SYSTEM", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: Theme.inkSoft, .kern: 0.8]).draw(at: NSPoint(x: 14, y: 12))
        if let img = NSImage(systemSymbolName: isOpen ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .bold).applying(.init(paletteColors: [hoverRegion == .header ? Theme.ink : Theme.inkFaint]))) {
            img.draw(in: NSRect(x: bounds.width - 14 - img.size.width, y: 12, width: img.size.width, height: img.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        guard isOpen else { return }
        let cpu = sampler.cpu.last ?? 0, ram = sampler.ram.last ?? 0
        statTile(tile(0), hovered: hoverRegion == .cpu, symbol: "cpu", title: "CPU", value: String(format: "%.0f%%", cpu * 100), fraction: cpu, accent: .systemBlue, history: sampler.cpu)
        statTile(tile(1), hovered: hoverRegion == .ram, symbol: "memorychip", title: "RAM", value: String(format: "%.1f / %.0f GB", sampler.usedRAM / 1_073_741_824, sampler.totalRAM / 1_073_741_824), fraction: ram, accent: .systemGreen, history: sampler.ram)

        // Network: one line.
        let n = netRect, mid = n.midY
        if hoverRegion == .network { NSColor.black.withAlphaComponent(0.05).setFill(); NSBezierPath(roundedRect: n, xRadius: 8, yRadius: 8).fill() }
        if app.offline {
            icon("wifi.slash", secondary, size: 12, cx: n.minX + 14, midY: mid)
            put(label("Offline", size: 12, weight: .medium, color: secondary, mono: false), x: n.minX + 30, midY: mid)
            icon("chevron.right", Theme.inkFaint, size: 9, cx: n.maxX - 12, midY: mid)
        } else {
            icon("arrow.down.circle.fill", .systemBlue, size: 13, cx: n.minX + 14, midY: mid, knockout: true)
            put(label(String(format: "%.1f Mbps", sampler.down), size: 12, weight: .medium), x: n.minX + 26, midY: mid)
            icon("arrow.up.circle.fill", .systemGreen, size: 13, cx: n.minX + 130, midY: mid, knockout: true)
            put(label(String(format: "%.1f Mbps", sampler.up), size: 12, weight: .medium), x: n.minX + 142, midY: mid)
            put(label(app.offlineWatcher.connection, size: 12, weight: .medium, color: secondary, mono: false), x: n.maxX - 10, midY: mid, right: true)
        }

        // Battery: one line.
        guard hasBattery else { return }
        let b = batRect, p = Reactions.readPower(), level = Double(p.percent)
        if hoverRegion == .battery { NSColor.black.withAlphaComponent(0.05).setFill(); NSBezierPath(roundedRect: b, xRadius: 8, yRadius: 8).fill() }
        let accent: NSColor = p.charging ? .systemGreen : level > 20 ? (level > 50 ? .systemGreen : .systemOrange) : .systemRed
        icon(p.charging ? "battery.100.bolt" : "battery.100", accent, size: 13, cx: b.minX + 14, midY: b.midY)
        bar(x: b.minX + 30, y: b.midY - 2.5, w: 150, fraction: level / 100, accent: accent)
        put(label("\(p.percent)%", size: 12, weight: .semibold, color: accent), x: b.minX + 188, midY: b.midY)
        put(label(Self.batteryText(p), size: 12, weight: .medium, color: p.charging ? .systemGreen : secondary, mono: false), x: b.maxX - 10, midY: b.midY, right: true)
        setAccessibilityValue("CPU \(Int(cpu * 100)) percent, memory \(Int(ram * 100)) percent, battery \(p.percent) percent")
    }

    /// "Charging", or "2:10 left" from the system's own estimate (nothing is computed here), else "On battery" / "Plugged in".
    private static func batteryText(_ p: PowerInfo) -> String {
        if p.charging { return "Charging" }
        if p.plugged { return "Plugged in" }
        let t = IOPSGetTimeRemainingEstimate()
        if t > 0 { let m = Int(t / 60); return String(format: "%d:%02d left", m / 60, m % 60) }
        return "On battery"
    }
}
