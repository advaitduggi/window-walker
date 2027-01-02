import AppKit

#if SELFTEST

/// Debug view (off by default): a small floating window that shows what the walker is doing right now (body lease, overlay slot, waiting
/// cues, presence bits, moods, bubble layers, animation keys, pending delays) and the last events that changed it, newest last.
/// Turn it on with `windowwalker://debug/on` (off: `debug/off`) or `defaults write local.windowwalker debugHud -bool YES`.
/// No timer: it redraws only when an event is noted (coalesced into the next main-queue turn), so times shown are "left at that moment".
/// Costs one `Bool` check per event while off. Never reads or changes behaviour.
enum Trace {
    static var on = false
    private(set) static var lines: [String] = []
    private static let capacity = 40
    private static var pending = false
    private static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    static func note(_ tag: String, _ kv: @autoclosure () -> String) {
        guard on else { return }
        lines.append("\(clock.string(from: Date())) \(tag) \(kv())")
        if lines.count > capacity { lines.removeFirst(lines.count - capacity) }
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { pending = false; DebugHud.shared?.refresh() }
    }
    static func clear() { lines = [] }
}

final class DebugHud: NSObject {
    static var shared: DebugHud?
    private let panel: NSPanel
    private let text: NSTextView
    private weak var walker: Walker?

    static func setOn(_ on: Bool, walker: Walker) {
        Trace.on = on
        UserDefaults.standard.set(on, forKey: "debugHud")
        if on {
            if shared == nil { shared = DebugHud(walker: walker) }
            Trace.note("hud", "on")
            shared?.panel.orderFrontRegardless(); shared?.refresh()
        } else {
            shared?.panel.orderOut(nil); shared = nil; Trace.clear()
        }
    }

    private init(walker: Walker) {
        self.walker = walker
        let w: CGFloat = 470, h: CGFloat = 560
        let screen = NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        panel = NSPanel(contentRect: NSRect(x: screen.maxX - w - 12, y: screen.maxY - h - 12, width: w, height: h),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "WindowWalker debug"
        panel.level = .floating; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        scroll.hasVerticalScroller = true; scroll.autoresizingMask = [.width, .height]; scroll.drawsBackground = false
        text = NSTextView(frame: scroll.bounds)
        text.isEditable = false; text.isSelectable = true; text.autoresizingMask = [.width]
        text.backgroundColor = NSColor(white: 0.08, alpha: 0.94); text.textColor = .white
        text.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        scroll.documentView = text
        panel.contentView = scroll
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: panel)
    }
    @objc private func closed() { if Trace.on { Trace.on = false; UserDefaults.standard.set(false, forKey: "debugHud"); DebugHud.shared = nil } }

    func refresh() {
        guard Trace.on, let w = walker else { return }
        let body = w.debugReport() + "\n── events (newest last) ──\n" + Trace.lines.joined(separator: "\n")
        let atBottom = (text.enclosingScrollView?.verticalScroller?.floatValue ?? 1) > 0.98
        text.string = body
        if atBottom { text.scrollToEndOfDocument(nil) }
    }
}

extension Walker {
    /// The live model, one line per thing. Reads only.
    func debugReport() -> String {
        let now = CACurrentMediaTime()
        func left(_ t: CFTimeInterval) -> String { String(format: "%+.2fs", t - now) }
        var o: [String] = []
        let bad = poseViolations()
        o.append("── pose check: \(bad.isEmpty ? "ok" : bad.joined(separator: "; ")) ──")
        o.append("── presence ──")
        o.append("state \(presence)  life [\(Life.names.filter { life.contains($0.0) }.map { $0.1 }.joined(separator: " "))]")
        o.append("art=\(artKey) pack=\(packState) transient=\(transientPack.map { "\($0)" } ?? "-") hold=\(packHold != nil) idleMix=\(idleMix) keepWalkSwap=\(keepWalkSwap)")
        o.append("moods claude=\(claude) music=\(musicOn) build=\(buildTool.map { "\($0)" } ?? "-") focus=\(focusOn) stayAwake=\(awakeBubble?.superlayer != nil)")
        o.append("activeCue=\(activeCue) lastCue=\(cueCounter) gestureToken=\(gestureToken)")
        o.append("── body lease ──")
        if let l = bodyLease { o.append("cue \(l.cue) \(l.kind)  peak \(left(l.peakAt))  ends \(left(l.endsAt))") } else { o.append("free") }
        o.append("── overlay slot ──")
        if let s = overlay { o.append("cue \(s.cue) \(s.kind.rawValue) \(s.state.rawValue) tag=\(s.art.tag ?? "-")  until \(left(s.until))" + (s.host != nil ? "  borrowing a bubble" : "")) } else { o.append("free") }
        if pendingCues.isEmpty { o.append("waiting: none") }
        for p in pendingCues { o.append("waiting cue \(p.cue) tag=\(p.art?.tag ?? "-") expires \(left(p.expires))") }
        o.append("── bubbles (layers) ──")
        func add(_ n: String, _ l: CALayer?) { if let l, l.superlayer != nil { o.append("\(n.padding(toLength: 7, withPad: " ", startingAt: 0)) \(l.name ?? "-")") } }
        add("badge", badge); add("music", musicBubble); add("claude", claudeBubble); add("build", buildBubble); add("focus", focusBubble); add("awake", awakeBubble)
        for (i, b) in pauseBubbles.enumerated() { add("pause\(i)", b) }
        let liveCue = overlay?.cue
        for l in (spriteLayer.sublayers ?? []) + [claudeBubble, buildBubble, focusBubble, musicBubble, awakeBubble].compactMap({ $0 }) {
            if let id = l.overlayCueID, id != liveCue { o.append("!! ORPHAN \(l.name ?? "")") }
        }
        o.append("── animations on the sprite ──")
        let keys = spriteLayer.animationKeys() ?? []
        o.append(keys.isEmpty ? "none" : keys.sorted().joined(separator: "  "))
        o.append("── scoped delays (finished ones linger until the next one is added) ──")
        let t = Scheduler.pendingCounts()
        o.append("body \(t.body)  overlay \(t.overlay)")
        return o.joined(separator: "\n")
    }
}
#else
/// Release builds carry no debug view: these are empty stand-ins so the call sites stay plain (the compiler removes them).
enum Trace {
    @inline(__always) static func note(_ tag: String, _ kv: @autoclosure () -> String) {}
}
enum DebugHud {
    @inline(__always) static func setOn(_ on: Bool, walker: Walker) {}
}
#endif
