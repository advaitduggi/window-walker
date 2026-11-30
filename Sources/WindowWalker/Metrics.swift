import AppKit
import Darwin

/// Live system numbers (CPU, memory, network speed) for the menu's metrics card. Nothing here runs while the menu is closed: the card
/// samples once a second with a timer that exists only while it is on screen, and every sample is a handful of cheap kernel calls.
final class SystemSampler {
    private(set) var cpu: [Double] = [], ram: [Double] = []
    private(set) var down = 0.0, up = 0.0          // Mbps
    private var lastTicks: (used: UInt64, total: UInt64)?
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?
    static let keep = 45
    let totalRAM = Double(ProcessInfo.processInfo.physicalMemory)
    private(set) var usedRAM = 0.0

    func sample() {
        push(&cpu, cpuFraction())
        usedRAM = memoryUsed()
        push(&ram, min(usedRAM / totalRAM, 1))
        networkSpeed()
    }

    private func push(_ a: inout [Double], _ v: Double) { a.append(v); if a.count > Self.keep { a.removeFirst(a.count - Self.keep) } }

    private func cpuFraction() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return cpu.last ?? 0 }
        let t = info.cpu_ticks
        let user = UInt64(t.0), sys = UInt64(t.1), idle = UInt64(t.2), nice = UInt64(t.3)
        let used = user + sys + nice, total = used + idle
        defer { lastTicks = (used, total) }
        guard let l = lastTicks, total > l.total else { return 0 }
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
}

/// The metrics card in the menu: CPU and memory with a history graph, network speed and the battery, in the panel's look.
final class MetricsView: NSView {
    override var isFlipped: Bool { true }
    static let height: CGFloat = 372
    private let sampler = SystemSampler()
    private var timer: Timer?
    private unowned let app: AppDelegate

    init(app: AppDelegate, width: CGFloat) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        sampler.sample()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.sampler.sample(); self?.needsDisplay = true }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)

    private func text(_ s: String, _ font: NSFont, _ color: NSColor, at p: NSPoint, right: CGFloat? = nil) {
        let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
        let w = str.size().width
        str.draw(at: NSPoint(x: right.map { $0 - w } ?? p.x, y: p.y))
    }

    private func symbol(_ name: String, _ color: NSColor, at p: NSPoint, size: CGFloat = 14) {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color])))?
            .draw(at: p, from: .zero, operation: .sourceOver, fraction: 1)
    }

    private func bar(_ r: NSRect, _ f: Double, _ color: NSColor) {
        Theme.plum.withAlphaComponent(0.12).setFill(); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        color.setFill(); NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: max(r.height, r.width * CGFloat(min(max(f, 0), 1))), height: r.height),
                                      xRadius: r.height / 2, yRadius: r.height / 2).fill()
    }

    private func graph(_ r: NSRect, _ values: [Double], _ color: NSColor) {
        guard values.count > 1 else { return }
        let step = r.width / CGFloat(SystemSampler.keep - 1)
        let x0 = r.maxX - CGFloat(values.count - 1) * step
        let line = NSBezierPath(), fill = NSBezierPath()
        for (i, v) in values.enumerated() {
            let p = NSPoint(x: x0 + CGFloat(i) * step, y: r.maxY - CGFloat(min(max(v, 0), 1)) * r.height)
            if i == 0 { line.move(to: p); fill.move(to: NSPoint(x: p.x, y: r.maxY)); fill.line(to: p) } else { line.line(to: p); fill.line(to: p) }
        }
        fill.line(to: NSPoint(x: r.maxX, y: r.maxY)); fill.close()
        color.withAlphaComponent(0.14).setFill(); fill.fill()
        color.setStroke(); line.lineWidth = 1.3; line.lineJoinStyle = .round; line.stroke()
    }

    private func tile(_ r: NSRect, symbol s: String, color: NSColor, title: String, value: String) {
        Theme.plum.withAlphaComponent(0.07).setFill(); NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
        symbol(s, color, at: NSPoint(x: r.minX + 10, y: r.minY + 9), size: 13)
        text(title, .systemFont(ofSize: 11.5), Theme.inkSoft, at: NSPoint(x: r.minX + 30, y: r.minY + 9))
        text(value, NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold), Theme.ink, at: NSPoint(x: r.minX + 10, y: r.minY + 29))
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, pad: CGFloat = 20, inner = w - 2 * pad
        // CPU
        let blue = NSColor.systemBlue, green = NSColor.systemGreen
        symbol("cpu", blue, at: NSPoint(x: pad, y: 8))
        text("CPU", .systemFont(ofSize: 14, weight: .semibold), Theme.ink, at: NSPoint(x: pad + 26, y: 8))
        text(String(format: "%.1f%%", (sampler.cpu.last ?? 0) * 100), mono, Theme.inkSoft, at: .zero, right: w - pad)
        bar(NSRect(x: pad, y: 32, width: inner, height: 7), sampler.cpu.last ?? 0, blue)
        graph(NSRect(x: pad, y: 46, width: inner, height: 32), sampler.cpu, blue)
        // RAM
        symbol("memorychip", green, at: NSPoint(x: pad, y: 92))
        text("RAM", .systemFont(ofSize: 14, weight: .semibold), Theme.ink, at: NSPoint(x: pad + 26, y: 92))
        text(String(format: "%.1f / %.1f GB", sampler.usedRAM / 1_073_741_824, sampler.totalRAM / 1_073_741_824), mono, Theme.inkSoft, at: .zero, right: w - pad)
        bar(NSRect(x: pad, y: 116, width: inner, height: 7), sampler.ram.last ?? 0, green)
        graph(NSRect(x: pad, y: 130, width: inner, height: 32), sampler.ram, green)
        // Network
        let net = NSRect(x: 8, y: 176, width: w - 16, height: 112)
        Theme.paintCard(in: net, fill: NSColor.white.withAlphaComponent(0.34), stroke: Theme.cardStroke, radius: 12)
        symbol("wifi", Theme.ink, at: NSPoint(x: net.minX + 12, y: net.minY + 12))
        text("Network", .systemFont(ofSize: 14, weight: .semibold), Theme.ink, at: NSPoint(x: net.minX + 38, y: net.minY + 12))
        text(app.offline ? "Offline" : "Connected", .systemFont(ofSize: 12.5), Theme.inkSoft, at: .zero, right: net.maxX - 14)
        let tw = (net.width - 12 * 3) / 2
        tile(NSRect(x: net.minX + 12, y: net.minY + 44, width: tw, height: 58), symbol: "arrow.down.circle.fill", color: blue, title: "Download", value: String(format: "%.2f Mbps", sampler.down))
        tile(NSRect(x: net.minX + 24 + tw, y: net.minY + 44, width: tw, height: 58), symbol: "arrow.up.circle.fill", color: green, title: "Upload", value: String(format: "%.2f Mbps", sampler.up))
        // Battery
        let p = Reactions.readPower()
        guard p.hasBattery else { return }
        let b = NSRect(x: 8, y: 300, width: w - 16, height: 64)
        Theme.paintCard(in: b, fill: NSColor.white.withAlphaComponent(0.34), stroke: Theme.cardStroke, radius: 12)
        symbol(p.plugged ? "battery.100.bolt" : "battery.100", Theme.ink, at: NSPoint(x: b.minX + 12, y: b.minY + 10))
        text("Battery", .systemFont(ofSize: 14, weight: .semibold), Theme.ink, at: NSPoint(x: b.minX + 42, y: b.minY + 10))
        text(p.charging ? "Charging" : p.plugged ? "Plugged in" : "On Battery", .systemFont(ofSize: 12.5), Theme.inkSoft, at: .zero, right: b.maxX - 14)
        let col: NSColor = p.percent <= 20 && !p.plugged ? .systemRed : .systemGreen
        bar(NSRect(x: b.minX + 14, y: b.minY + 40, width: b.width - 28 - 52, height: 8), Double(p.percent) / 100, col)
        text("\(p.percent)%", NSFont.monospacedSystemFont(ofSize: 13, weight: .bold), col, at: .zero, right: b.maxX - 14)
    }
}
