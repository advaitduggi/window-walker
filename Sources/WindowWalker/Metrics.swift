import AppKit
import Darwin

/// Live system numbers (CPU, memory, network speed) for the menu's metrics card. One sample a second (a few cheap kernel calls) keeps the
/// last minute of history, so the charts are already full when the menu opens.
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
/// The metrics card in the menu, laid out like PokeBar's stats section: CPU and memory rows with a bar and a history chart, a Network
/// card (status, address, download / upload tiles) and a Battery card. Drawn in one pass (a flipped view, top-down coordinates).
final class MetricsView: NSView {
    private unowned let app: AppDelegate
    private var sampler: SystemSampler { app.sampler }
    private let hasBattery: Bool
    private let localIP = SystemSampler.localIP()
    override var isFlipped: Bool { true }

    static func heightFor(battery: Bool) -> CGFloat { 10 + 65 + 8 + 65 + 8 + 112 + (battery ? 8 + 52 : 0) + 10 }

    init(app: AppDelegate, width: CGFloat) {
        self.app = app
        hasBattery = Reactions.readPower().hasBattery
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.heightFor(battery: hasBattery)))
        autoresizingMask = [.width]
        setAccessibilityElement(true); setAccessibilityLabel("System metrics")
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The app samples all the time (see `AppDelegate.startMetrics`), so the charts are full the moment the menu opens; this view only
    /// redraws when a sample arrives, and only while it is on screen.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        app.metricsTick = window == nil ? nil : { [weak self] in self?.needsDisplay = true }
    }
    deinit { if app.metricsTick != nil { app.metricsTick = nil } }

    // MARK: Drawing helpers (all coordinates top-down)

    private let secondary = NSColor.black.withAlphaComponent(0.5)

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor = Theme.ink, mono: Bool = false) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight),
                                                   .foregroundColor: color])
    }

    /// Text with its left edge (or right edge) at x, vertically centred on `midY`.
    private func put(_ a: NSAttributedString, x: CGFloat, midY: CGFloat, right: Bool = false) {
        let sz = a.size()
        a.draw(at: NSPoint(x: right ? x - sz.width : x, y: midY - sz.height / 2))
    }

    /// An SF Symbol of `size` points centred on (cx, midY); drawn with the flipped flag so it is the right way up.
    private func icon(_ name: String, _ color: NSColor, size: CGFloat, cx: CGFloat, midY: CGFloat, knockout: Bool = false) {
        // `knockout`: a filled circle with its arrow in white (the transfer tiles)
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: knockout ? [.white, color] : [color]))) else { return }
        let r = NSRect(x: cx - img.size.width / 2, y: midY - img.size.height / 2, width: img.size.width, height: img.size.height)
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func capsule(_ r: NSRect, _ color: NSColor) { color.setFill(); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill() }

    private func bar(x: CGFloat, y: CGFloat, w: CGFloat, fraction: Double, accent: NSColor) {
        capsule(NSRect(x: x, y: y, width: w, height: 7), NSColor.black.withAlphaComponent(0.08))
        capsule(NSRect(x: x, y: y, width: max(4, w * CGFloat(min(max(fraction, 0), 1))), height: 7), accent.withAlphaComponent(0.9))
    }

    /// PokeBar's MiniLineChart: faint grid lines at 25 / 50 / 75 %, a gradient area and a thin line, scaled to the biggest value.
    private func chart(_ r: NSRect, _ values: [Double], _ accent: NSColor) {
        let data = values.map { $0 * 100 }
        guard data.count > 1 else { return }
        let maxVal = 100.0   // an honest 0-100 % scale: a quiet Mac stays near the bottom, a busy one climbs
        let step = r.width / CGFloat(SystemSampler.keep - 1)
        let x0 = r.maxX - step * CGFloat(data.count - 1)   // the newest sample is at the right edge, older ones scroll left
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: r).addClip()
        for f in [0.25, 0.5, 0.75] {
            let y = r.maxY - r.height * CGFloat(f * 100 / maxVal)
            let g = NSBezierPath(); g.move(to: NSPoint(x: r.minX, y: y)); g.line(to: NSPoint(x: r.maxX, y: y))
            NSColor.black.withAlphaComponent(0.06).setStroke(); g.lineWidth = 0.5; g.stroke()
        }
        let area = NSBezierPath(), line = NSBezierPath()
        area.move(to: NSPoint(x: x0, y: r.maxY))
        for (i, v) in data.enumerated() {
            let p = NSPoint(x: x0 + step * CGFloat(i), y: r.maxY - r.height * CGFloat(v / maxVal))
            area.line(to: p)
            if i == 0 { line.move(to: p) } else { line.line(to: p) }
        }
        area.line(to: NSPoint(x: r.maxX, y: r.maxY)); area.close()
        NSGradient(starting: accent.withAlphaComponent(0.25), ending: accent.withAlphaComponent(0.03))?.draw(in: area, angle: 90)   // flipped: 90 = top to bottom
        accent.withAlphaComponent(0.8).setStroke(); line.lineWidth = 1.2; line.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func statRow(y: CGFloat, x: CGFloat, w: CGFloat, symbol: String, title: String, value: String, fraction: Double, accent: NSColor, history: [Double]) {
        icon(symbol, accent, size: 14, cx: x + 11, midY: y + 8)
        put(label(title, size: 13, weight: .semibold), x: x + 30, midY: y + 8)
        put(label(value, size: 13, weight: .medium, color: secondary, mono: true), x: x + w, midY: y + 8, right: true)
        bar(x: x, y: y + 22, w: w, fraction: fraction, accent: accent)
        chart(NSRect(x: x, y: y + 35, width: w, height: 30), history, accent)
    }

    private func tile(_ r: NSRect, symbol: String, accent: NSColor, title: String, value: String) {
        NSColor.black.withAlphaComponent(0.05).setFill(); NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        icon(symbol, accent, size: 15, cx: r.minX + 10 + 8, midY: r.minY + 6 + 8, knockout: true)
        put(label(title, size: 12, weight: .medium, color: secondary), x: r.minX + 10 + 24, midY: r.minY + 6 + 8)
        put(label(value, size: 14, weight: .semibold, mono: true), x: r.minX + 10, midY: r.minY + 6 + 16 + 4 + 8)
    }

    private func subCard(_ r: NSRect) {
        NSColor.black.withAlphaComponent(0.04).setFill(); NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        // The home screen's content card is the outer card (PokeBar's stats section), so only its contents are drawn here.
        let x: CGFloat = 12, w = bounds.width - 24
        var y: CGFloat = 10
        let cpu = sampler.cpu.last ?? 0, ram = sampler.ram.last ?? 0
        statRow(y: y, x: x, w: w, symbol: "cpu", title: "CPU", value: String(format: "%.1f%%", cpu * 100), fraction: cpu, accent: .systemBlue, history: sampler.cpu)
        y += 65 + 8
        statRow(y: y, x: x, w: w, symbol: "memorychip", title: "RAM", value: String(format: "%.1f / %.1f GB", sampler.usedRAM / 1_073_741_824, sampler.totalRAM / 1_073_741_824),
                fraction: ram, accent: .systemGreen, history: sampler.ram)
        y += 65 + 8

        // Network
        let net = NSRect(x: x, y: y, width: w, height: 112)
        subCard(net)
        let ix = net.minX + 10, iw = net.width - 20
        let h1 = net.minY + 8 + 8
        icon("wifi", Theme.ink, size: 13, cx: ix + 9, midY: h1)
        put(label("Network", size: 13, weight: .semibold), x: ix + 28, midY: h1)
        put(label(app.offline ? "Not connected" : "Connected", size: 12, weight: .medium, color: secondary), x: ix + iw, midY: h1, right: true)
        let rowY = h1 + 8 + 16
        icon("globe", secondary, size: 12, cx: ix + 7, midY: rowY)
        put(label("Local IP", size: 12, weight: .medium, color: secondary), x: ix + 20, midY: rowY)
        put(label(localIP, size: 13, weight: .semibold, mono: true), x: ix + iw, midY: rowY, right: true)
        let tw = (iw - 8) / 2, ty = rowY + 8 + 8
        tile(NSRect(x: ix, y: ty, width: tw, height: 44), symbol: "arrow.down.circle.fill", accent: .systemBlue, title: "Download", value: String(format: "%.2f Mbps", sampler.down))
        tile(NSRect(x: ix + tw + 8, y: ty, width: tw, height: 44), symbol: "arrow.up.circle.fill", accent: .systemGreen, title: "Upload", value: String(format: "%.2f Mbps", sampler.up))
        y += 112

        // Battery
        guard hasBattery else { return }
        y += 8
        let p = Reactions.readPower()
        let level = Double(p.percent)
        let accent: NSColor = level > 50 ? .systemGreen : level > 20 ? .systemOrange : .systemRed
        let b = NSRect(x: x, y: y, width: w, height: 52)
        subCard(b)
        let bx = b.minX + 10, bw = b.width - 20
        let h2 = b.minY + 8 + 8
        icon("battery.100", Theme.ink, size: 13, cx: bx + 10, midY: h2)
        put(label("Battery", size: 13, weight: .semibold), x: bx + 28, midY: h2)
        let status = p.charging ? "Charging" : p.plugged ? "Plugged In" : "On Battery"
        let sIcon = p.charging ? "bolt.fill" : p.plugged ? "powerplug.fill" : "battery.0"
        let st = label(status, size: 12, weight: .medium, color: secondary)
        put(st, x: bx + bw, midY: h2, right: true)
        icon(sIcon, p.charging ? .systemYellow : secondary, size: 11, cx: bx + bw - st.size().width - 9, midY: h2)
        let by = h2 + 8 + 8
        bar(x: bx, y: by - 3.5, w: bw - 52, fraction: level / 100, accent: accent)
        put(label("\(p.percent)%", size: 13, weight: .semibold, color: accent, mono: true), x: bx + bw, midY: by, right: true)
    }
}
