import AppKit

/// Settings search: an index of every row on every page (title + subtitle text read from the row's own labels, plus a few hand-written keywords),
/// built when the pages are (re)built, and a results view. Nothing is stored or kept alive beyond the page views themselves.
final class SettingsSearch {
    struct Entry { let page: String, title: String, haystack: String, row: NSView }
    private(set) var entries: [Entry] = []

    /// Words people type that the row's own text does not contain. Keyed by a lowercase substring of the row title.
    static let keywords: [String: String] = [
        "sound blips": "audio chirp beep noise speaker", "volume": "loud quiet audio", "haptic": "trackpad vibration tap feel",
        "claude code": "ai agent hooks session", "build buddy": "xcode compile hammer npm cargo", "git buddy": "push pull commit merge",
        "ground shadow": "sun light", "footprints": "prints trail steps", "roam": "wander random walk",
        "sleep at night": "bedtime nap lie down", "bedtime": "sleep night", "wake time": "morning alarm",
        "overlap below the bar": "size fit sink", "gap above the head": "size fit margin top",
        "keep animations in sync": "smart auto align solver", "re-sync": "refit solver fit sizes",
        "notch": "portal camera hole macbook", "shiny": "sparkle alternate colour color variant",
        "meeting": "camera microphone call hide", "focus": "pomodoro timer break work", "headphones": "audio bluetooth",
        "drives": "usb disk eject volume", "battery": "charger power plug", "reset all": "defaults clear restore",
        "login": "startup launch boot", "wardrobe": "app pair swap outfit", "credits": "artists license attribution spritecollab",
        "replay editor tour": "help tutorial guide", "replay hints": "help tips right click",
        "help & symbols": "icons bubbles legend", "sprites folder": "gif files finder",
    ]

    func rebuild(pages: [(title: String, view: FlippedView)]) {
        entries = []
        for p in pages {
            for row in p.view.subviews {
                var texts: [String] = []
                func walk(_ v: NSView) {
                    if let f = v as? NSTextField, !f.stringValue.isEmpty { texts.append(f.stringValue) }
                    v.subviews.forEach(walk)
                }
                walk(row)
                guard let title = texts.first, title.count > 1, !(row is HintRowView) else { continue }
                var hay = texts.joined(separator: " ").lowercased()
                let lt = title.lowercased()
                for (k, extra) in Self.keywords where lt.contains(k) { hay += " " + extra }
                entries.append(Entry(page: p.title, title: title, haystack: hay, row: row))
            }
        }
    }

    /// Rows containing every typed word (case-insensitive), titles first, at most 30.
    func search(_ q: String) -> [Entry] {
        let words = q.lowercased().split(whereSeparator: { $0 == " " }).map(String.init)
        guard !words.isEmpty else { return [] }
        let hits = entries.filter { e in words.allSatisfy { e.haystack.contains($0) } }
        let inTitle = hits.filter { e in words.allSatisfy { e.title.lowercased().contains($0) } }
        return Array((inTitle + hits.filter { h in !inTitle.contains { $0.row === h.row } }).prefix(30))
    }
}

/// One line in the results list: title, the page it lives on, click to go there.
final class SearchResultRow: NSView {
    static let height: CGFloat = 40
    override var isFlipped: Bool { true }
    private let title: String, page: String, onTap: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    init(title: String, page: String, width: CGFloat, onTap: @escaping () -> Void) {
        self.title = title; self.page = page; self.onTap = onTap
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("\(title), \(page)")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseDown(with event: NSEvent) { onTap() }
    override func accessibilityPerformPress() -> Bool { onTap(); return true }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 10, dy: 2)
        Theme.paintCard(in: r, fill: NSColor.white.withAlphaComponent(hover ? 0.7 : 0.45), stroke: Theme.headerStroke, radius: 9)
        (title as NSString).draw(at: NSPoint(x: 22, y: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: Theme.ink])
        let shown = page == "More" ? "Settings" : page
        (shown as NSString).draw(at: NSPoint(x: 22, y: 22), withAttributes: [.font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: Theme.inkSoft])
    }
}
