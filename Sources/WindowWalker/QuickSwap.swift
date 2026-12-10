import AppKit

/// Up to six buddies kept for one-click swaps, shown as a card under the panel's header (`quickSwaps` default: sprite paths).
extension AppDelegate {
    static let quickSwapMax = 6

    var quickSwaps: [String] {
        let all = (defaults.stringArray(forKey: "quickSwaps") ?? []).filter { FileManager.default.fileExists(atPath: $0) }
        return Array(all.prefix(Self.quickSwapMax))
    }
    func addQuickSwap(_ path: String) {
        var l = quickSwaps
        guard !l.contains(path), l.count < Self.quickSwapMax else { return }
        l.append(path); defaults.set(l, forKey: "quickSwaps")
        ensureLooks(path)   // a saved buddy is ready to swap to
    }
    /// The pin star: pins the buddy (when there is room) or unpins it. Returns what happened, for the toast.
    enum PinResult { case pinned, unpinned, full }
    func togglePin(_ path: String) -> PinResult {
        if quickSwaps.contains(path) { removeQuickSwap(path); return .unpinned }
        guard quickSwaps.count < Self.quickSwapMax else { return .full }
        addQuickSwap(path); return .pinned
    }
    func removeQuickSwap(_ path: String) { defaults.set(quickSwaps.filter { $0 != path }, forKey: "quickSwaps") }
}

/// The quick-swap card: the saved buddies as portraits sharing the full width, a dashed plus box to add one (until there are five),
/// a little x on hover (or a right click) to remove one. The buddy that is out has a red frame.
final class QuickSwapView: PanelCard {
    static let height: CGFloat = 34 + 57 + 12   // header line + one square cell (see `cell`) + margin
    private unowned let app: AppDelegate
    var onSwap: ((String) -> Void)?
    var onAdd: (() -> Void)?
    var onRemove: ((String) -> Void)?
    var onEdit: ((String) -> Void)?   // open the settings window on this buddy without putting it on the bar
    var adding = false { didSet { needsDisplay = true } }   // the picker is open to choose one to add
    private var paths: [String] = []
    private var hover: Int? { didSet { needsDisplay = true } }   // cell index under the pointer

    init(app: AppDelegate, width: CGFloat) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        paths = app.quickSwaps
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityLabel("Quick swap")
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() { paths = app.quickSwaps; needsDisplay = true }

    private var cellCount: Int { AppDelegate.quickSwapMax }   // six squares always there; the empty ones show a plus
    private func cell(_ i: Int) -> NSRect {   // squares sharing the full width
        let inset: CGFloat = 12, gap: CGFloat = 6, n = CGFloat(cellCount)
        let side = (bounds.width - 2 * inset - (n - 1) * gap) / n
        return NSRect(x: inset + CGFloat(i) * (side + gap), y: 34, width: side, height: side)
    }
    private func index(at p: NSPoint) -> Int? { (0..<cellCount).first { cell($0).contains(p) } }
    private func editBox(_ i: Int) -> NSRect { let c = cell(i); return NSRect(x: c.minX + 4, y: c.minY + 4, width: 18, height: 18) }
    private func closeBox(_ i: Int) -> NSRect { let c = cell(i); return NSRect(x: c.maxX - 22, y: c.minY + 4, width: 18, height: 18) }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSAttributedString(string: "QUICK SWAP", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: Theme.inkSoft, .kern: 0.8])
            .draw(at: NSPoint(x: 14, y: 12))
        let count = NSAttributedString(string: adding ? "Pick a buddy to add…" : "\(paths.count) of \(AppDelegate.quickSwapMax)", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: adding ? ToggleControl.ballRed : Theme.inkFaint])
        count.draw(at: NSPoint(x: bounds.width - 14 - count.size().width, y: 12))
        for i in 0..<cellCount {
            let c = cell(i)
            let path = NSBezierPath(roundedRect: c, xRadius: 9, yRadius: 9)
            if i < paths.count {
                let p = paths[i], current = p == app.spritePath
                (hover == i ? NSColor.white.withAlphaComponent(0.75) : NSColor.white.withAlphaComponent(0.5)).setFill(); path.fill()
                if let img = portraitImage(for: URL(fileURLWithPath: p)) ?? previewImage(for: URL(fileURLWithPath: p)) {
                    // always a square picture: the middle square of the portrait fills the cell
                    let side = CGFloat(min(img.width, img.height))
                    let crop = CGRect(x: (CGFloat(img.width) - side) / 2, y: (CGFloat(img.height) - side) / 2, width: side, height: side)
                    if let sq = img.cropping(to: crop) {
                        NSGraphicsContext.current?.saveGraphicsState()
                        path.addClip()
                        NSImage(cgImage: sq, size: NSSize(width: side, height: side))
                            .draw(in: c, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
                        NSGraphicsContext.current?.restoreGraphicsState()
                    }
                }
                if current { ToggleControl.ballRed.setStroke(); path.lineWidth = 2.5; path.stroke() } else { Theme.cardStroke.setStroke(); path.lineWidth = 1; path.stroke() }
                if hover == i {   // edit (top left) and remove (top right)
                    let e = editBox(i)
                    NSColor(white: 0.12, alpha: 0.78).setFill(); NSBezierPath(ovalIn: e).fill()
                    NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Edit")?
                        .withSymbolConfiguration(.init(pointSize: 9, weight: .bold).applying(.init(paletteColors: [.white])))?
                        .draw(in: NSRect(x: e.minX + 3, y: e.minY + 3, width: 12, height: 12))
                    let b = closeBox(i)
                    NSColor(white: 0.12, alpha: 0.78).setFill(); NSBezierPath(ovalIn: b).fill()
                    NSAttributedString(string: "×", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: NSColor.white])
                        .draw(at: NSPoint(x: b.midX - 4.5, y: b.midY - 9))
                }
            } else {   // the plus box
                (hover == i || adding ? NSColor.white.withAlphaComponent(0.6) : NSColor.white.withAlphaComponent(0.25)).setFill(); path.fill()
                (adding ? ToggleControl.ballRed : Theme.inkFaint).setStroke(); path.lineWidth = 1.5; path.setLineDash([5, 4], count: 2, phase: 0); path.stroke()
                let r = c.width * 0.18
                (adding ? ToggleControl.ballRed : Theme.inkSoft).setFill()
                NSRect(x: c.midX - r, y: c.midY - 1.5, width: 2 * r, height: 3).fill(); NSRect(x: c.midX - 1.5, y: c.midY - r, width: 3, height: 2 * r).fill()
            }
        }
    }

    override func mouseMoved(with event: NSEvent) { hover = index(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover = nil }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = index(at: p) else { return }
        if i >= paths.count { onAdd?(); return }
        if closeBox(i).contains(p) { onRemove?(paths[i]) } else if editBox(i).contains(p) { onEdit?(paths[i]) } else { onSwap?(paths[i]) }
    }
    override func rightMouseDown(with event: NSEvent) {   // a right click edits too
        guard let i = index(at: convert(event.locationInWindow, from: nil)), i < paths.count else { return }
        onEdit?(paths[i])
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
