import AppKit

/// The moments that trigger one of a buddy's animations. The user can pick, per buddy, which animation each one plays (Settings > Events tab);
/// no pick keeps the usual behaviour. Stored as `eventAnims` = `[sprite path: [event id: variation key]]`.
struct EventSlot {
    let id: String
    let title: String
    let caption: String
    let statesOnly: Bool   // stands still in a mood's art: the buddy's own extra animations cannot be used
    let allowsWalk: Bool   // "keep walking" is a sensible pick
}

enum EventSlots {
    static let all: [EventSlot] = [
        EventSlot(id: "done", title: "CLAUDE FINISHES", caption: "plays once when a Claude Code task is done", statesOnly: false, allowsWalk: false),
        EventSlot(id: "waiting", title: "CLAUDE WAITS FOR YOU", caption: "what it does while Claude needs an answer", statesOnly: true, allowsWalk: true),
        EventSlot(id: "success", title: "SOMETHING WORKED", caption: "passed build or test, finished task, end of Focus", statesOnly: false, allowsWalk: false),
        EventSlot(id: "failure", title: "SOMETHING FAILED", caption: "failed build or command, low battery", statesOnly: false, allowsWalk: false),
        EventSlot(id: "trouble", title: "MAC IN TROUBLE", caption: "too hot, low memory, drive pulled, disk full", statesOnly: false, allowsWalk: false),
        EventSlot(id: "notice", title: "SMALL REACTIONS", caption: "the hop when you open the menu or a bubble pops", statesOnly: false, allowsWalk: false),
        EventSlot(id: "wake", title: "WAKING UP", caption: "what it does when it wakes up", statesOnly: false, allowsWalk: false),
        EventSlot(id: "stops", title: "PAUSES ON THE BAR", caption: "what it does when it stops during a walk", statesOnly: false, allowsWalk: false),
    ]
}

extension AppDelegate {
    func eventChoices(for path: String?) -> [String: String] {
        guard let path, let all = defaults.dictionary(forKey: "eventAnims") as? [String: [String: String]] else { return [:] }
        return all[path] ?? [:]
    }

    /// Saves this buddy's picks and, when it is the one on the bar, makes them count at once.
    func setEventChoices(_ path: String, _ choices: [String: String]) {
        var all = defaults.dictionary(forKey: "eventAnims") as? [String: [String: String]] ?? [:]
        all[path] = choices.isEmpty ? nil : choices
        defaults.set(all, forKey: "eventAnims")
        if path == spritePath { walker.eventsChanged() }
    }
}

/// The Events pane of the studio: one pixel row per event with the animation it plays, to step through with the arrows.
final class EventsPanel: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    struct Option { var key: String?; var name: String; var image: CGImage? }   // key nil = the usual behaviour
    struct Row { var id: String; var title: String; var caption: String; var options: [Option]; var index: Int }
    var rows: [Row] = [] { didSet { needsDisplay = true } }   // both pages' rows; a battle row's id starts with "move"
    var battlePage = false { didSet { needsDisplay = true } }
    var battleNote: String? { didSet { needsDisplay = true } }                // why the battle page is empty
    private var shown: [Int] { rows.indices.filter { rows[$0].id.hasPrefix("move") == battlePage } }
    private var tabs: [(battle: Bool, rect: NSRect)] { [(false, NSRect(x: bounds.width - 168, y: 4, width: 78, height: 20)), (true, NSRect(x: bounds.width - 86, y: 4, width: 74, height: 20))] }
    var emptyNote: String? { didSet { needsDisplay = true } }
    var onChange: ((String, String?) -> Void)?
    private var hover = -1 { didSet { if hover != oldValue { needsDisplay = true } } }

    private let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
    private let cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
    private let top: CGFloat = 30, gap: CGFloat = 6, controlW: CGFloat = 236

    private var rowH: CGFloat { shown.isEmpty ? 40 : min(46, (bounds.height - top - 10 - gap * CGFloat(shown.count - 1)) / CGFloat(shown.count)) }
    private func rect(_ i: Int) -> NSRect { NSRect(x: 12, y: top + CGFloat(i) * (rowH + gap), width: bounds.width - 24, height: rowH) }
    private func control(_ i: Int) -> NSRect { let r = rect(i); return NSRect(x: r.maxX - controlW - 8, y: r.minY + 4, width: controlW, height: r.height - 8) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.10, green: 0.09, blue: 0.15, alpha: 0.97).setFill(); bounds.fill()
        let mono = { (size: CGFloat, w: NSFont.Weight, a: CGFloat) in [NSAttributedString.Key.font: NSFont.monospacedSystemFont(ofSize: size, weight: w), .foregroundColor: self.cream.withAlphaComponent(a)] }
        NSAttributedString(string: battlePage ? "BATTLE · ITS MOVES' ANIMATIONS" : "EVENTS · WHAT IT DOES FOR EACH", attributes: mono(10, .heavy, 0.85)).draw(at: NSPoint(x: 14, y: 8))
        for t in tabs {
            (t.battle == battlePage ? ToggleControl.ballRed : NSColor(srgbRed: 0.30, green: 0.22, blue: 0.27, alpha: 1)).setFill(); PixelShape.block(t.rect, notch: 2).fill()
            NSAttributedString(string: t.battle ? "BATTLE" : "MOMENTS", attributes: mono(9, .heavy, 1)).draw(at: NSPoint(x: t.rect.minX + (t.battle ? 18 : 17), y: t.rect.minY + 4))
        }
        if let n = emptyNote ?? (battlePage ? battleNote : nil) {
            NSAttributedString(string: n, attributes: mono(11, .medium, 0.7)).draw(in: NSRect(x: 24, y: top + 20, width: bounds.width - 48, height: 60)); return
        }
        for (i, row) in shown.map({ rows[$0] }).enumerated() {
            let r = rect(i)
            ink.setFill(); PixelShape.block(r, notch: 3).fill()
            NSColor(srgbRed: 0.24, green: 0.17, blue: 0.21, alpha: hover == i ? 1 : 0.95).setFill(); PixelShape.block(r.insetBy(dx: 2, dy: 2), notch: 2).fill()
            NSAttributedString(string: row.title, attributes: mono(10, .heavy, 1)).draw(at: NSPoint(x: r.minX + 12, y: r.minY + r.height / 2 - 14))
            NSAttributedString(string: row.caption, attributes: mono(8, .regular, 0.6)).draw(in: NSRect(x: r.minX + 12, y: r.minY + r.height / 2 + 1, width: r.width - controlW - 30, height: 12))
            let c = control(i), opt = row.options[row.index]
            ink.setFill(); PixelShape.block(c, notch: 2).fill()
            (opt.key == nil ? NSColor(srgbRed: 0.30, green: 0.22, blue: 0.27, alpha: 1) : ToggleControl.ballRed).setFill(); PixelShape.block(c.insetBy(dx: 2, dy: 2), notch: 2).fill()
            for (dx, dir) in [(c.minX + 8, CGFloat(-1)), (c.maxX - 8, CGFloat(1))] {   // the two arrows
                cream.setFill()
                let p = NSBezierPath(); p.move(to: NSPoint(x: dx + dir * 3, y: c.midY - 5)); p.line(to: NSPoint(x: dx - dir * 3, y: c.midY)); p.line(to: NSPoint(x: dx + dir * 3, y: c.midY + 5)); p.close(); p.fill()
            }
            var x = c.minX + 22
            if let img = opt.image {
                let box = NSRect(x: x, y: c.minY + 4, width: c.height - 8, height: c.height - 8)
                let sc = min(box.width / CGFloat(img.width), box.height / CGFloat(img.height))
                let sz = NSSize(width: CGFloat(img.width) * sc, height: CGFloat(img.height) * sc)
                NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                    .draw(in: NSRect(x: box.midX - sz.width / 2, y: box.maxY - sz.height, width: sz.width, height: sz.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
                x += box.width + 6
            }
            let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
            var attrs = mono(10, .heavy, 1); attrs[.paragraphStyle] = para
            let t = NSAttributedString(string: opt.name.uppercased(), attributes: attrs)
            t.draw(in: NSRect(x: x, y: c.midY - 7, width: c.maxX - 22 - x, height: 14))
        }
    }

    private func index(at p: NSPoint) -> Int? { (0..<shown.count).first { rect($0).contains(p) } }
    override func mouseMoved(with event: NSEvent) { hover = index(at: convert(event.locationInWindow, from: nil)) ?? -1 }
    override func mouseExited(with event: NSEvent) { hover = -1 }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let t = tabs.first(where: { $0.rect.contains(p) }) { battlePage = t.battle; hover = -1; return }
        guard let slot = index(at: p), control(slot).insetBy(dx: -4, dy: -4).contains(p) || rect(slot).contains(p) else { return }
        let i = shown[slot]
        let n = rows[i].options.count
        guard n > 1 else { return }
        let left = p.x < control(slot).minX + 26 && control(slot).contains(p)
        let step = left || (event.modifierFlags.contains(.shift)) ? n - 1 : 1
        rows[i].index = (rows[i].index + step) % n
        onChange?(rows[i].id, rows[i].options[rows[i].index].key)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
