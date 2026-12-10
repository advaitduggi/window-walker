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
    /// Stores a new order (also used by Undo). Only existing buddies, at most six, no duplicates.
    func setQuickSwaps(_ list: [String]) {
        var seen = Set<String>()
        defaults.set(list.filter { seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0) }.prefix(Self.quickSwapMax).map { $0 }, forKey: "quickSwaps")
    }
    func removeQuickSwap(_ path: String) { defaults.set(quickSwaps.filter { $0 != path }, forKey: "quickSwaps") }
}

/// The quick-swap card: up to six saved buddies as square portraits sharing the width. Click swaps (the red frame slides to the new cell),
/// drag reorders (drop outside the card to remove), right click opens a menu (Edit looks…, Move, Remove), Cmd-1…6 swap, the arrow keys move
/// between cells and Return swaps. Pinning happens from the header's star or the buddy list's stars; removals and pins come with an Undo toast.
final class QuickSwapView: PanelCard {
    static let height: CGFloat = 34 + 57 + 12   // header line + one square cell (see `cell`) + margin
    private unowned let app: AppDelegate
    var onSwap: ((String) -> Void)?
    var onAdd: (() -> Void)?
    var onEdit: ((String) -> Void)?   // open the settings window on this buddy without putting it on the bar
    private var paths: [String] = []
    private var cellLayers: [String: CALayer] = [:]
    private let frameLayer = CAShapeLayer()       // the red frame round the buddy that is out; it slides
    private let cellHost = CALayer()
    private var hover: Int? { didSet { if hover != oldValue { needsDisplay = true; updateBadges() } } }
    private var focusIndex: Int? { didSet { needsDisplay = true } }
    private var commandHeld = false { didSet { if commandHeld != oldValue { updateBadges() } } }
    private var flagsMonitor: Any?
    private var images: [String: CGImage] = [:]
    // drag state
    private var dragPath: String?, dragFrom = 0, dragPoint = NSPoint.zero, downPoint = NSPoint.zero, dragging = false
    // toast
    private let toastView = QuickToast()
    private var toastWork: DispatchWorkItem?
    private var animate: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(app: AppDelegate, width: CGFloat) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        wantsLayer = true
        paths = app.quickSwaps
        cellHost.frame = bounds
        layer?.addSublayer(cellHost)
        frameLayer.fillColor = nil; frameLayer.strokeColor = ToggleControl.ballRed.cgColor; frameLayer.lineWidth = 2.5
        cellHost.addSublayer(frameLayer)
        toastView.isHidden = true
        addSubview(toastView)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Quick swap")
        syncCells(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let m = flagsMonitor { NSEvent.removeMonitor(m); flagsMonitor = nil }
        guard window != nil else { return }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.commandHeld = e.modifierFlags.contains(.command); return e }
    }
    deinit { if let m = flagsMonitor { NSEvent.removeMonitor(m) } }

    func refresh() { paths = app.quickSwaps; syncCells(animated: true); needsDisplay = true }

    private var cellCount: Int { AppDelegate.quickSwapMax }   // six squares always there; the empty ones show a plus
    private func slot(_ i: Int) -> NSRect {   // squares sharing the full width
        let inset: CGFloat = 12, gap: CGFloat = 6, n = CGFloat(cellCount)
        let side = (bounds.width - 2 * inset - (n - 1) * gap) / n
        return NSRect(x: inset + CGFloat(i) * (side + gap), y: 34, width: side, height: side)
    }
    private func index(at p: NSPoint) -> Int? { (0..<cellCount).first { slot($0).insetBy(dx: -3, dy: -3).contains(p) } }
    /// Layers use the layer's own (bottom-up) coordinates; this view is flipped.
    private func layerRect(_ r: NSRect) -> CGRect { CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height) }

    private func square(_ path: String) -> CGImage? {
        if let c = images[path] { return c }
        let url = URL(fileURLWithPath: path)
        guard let img = portraitImage(for: url) ?? previewImage(for: url) else { return nil }
        let side = CGFloat(min(img.width, img.height))
        let crop = CGRect(x: (CGFloat(img.width) - side) / 2, y: (CGFloat(img.height) - side) / 2, width: side, height: side)
        let sq = img.cropping(to: crop)
        if let sq { images[path] = sq }
        return sq
    }

    /// Puts one layer per buddy in its slot and the red frame on the one that is out. Slides when `animated` (and Reduce Motion is off).
    private func syncCells(animated: Bool) {
        let move = animated && animate
        CATransaction.begin()
        CATransaction.setDisableActions(!move)
        CATransaction.setAnimationDuration(0.18)
        for (path, l) in cellLayers where !paths.contains(path) { l.removeFromSuperlayer(); cellLayers[path] = nil }
        for (i, path) in paths.enumerated() {
            let l: CALayer
            if let have = cellLayers[path] { l = have } else {
                l = CALayer(); l.cornerRadius = 9; l.cornerCurve = .continuous; l.masksToBounds = true
                l.magnificationFilter = .nearest; l.contentsGravity = .resizeAspectFill
                l.borderColor = Theme.cardStroke.cgColor; l.borderWidth = 1
                l.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
                l.contents = square(path)
                l.backgroundColor = NSColor.white.withAlphaComponent(0.5).cgColor
                l.actions = ["position": NSNull(), "bounds": NSNull()]   // only our own slide animates (below)
                cellHost.insertSublayer(l, below: frameLayer)
                cellLayers[path] = l
                l.frame = layerRect(slot(i))
            }
            if dragging, path == dragPath { continue }
            let target = layerRect(dragging ? displaced(i, path) : slot(i))
            if move, l.superlayer != nil, l.frame != target {
                let a = CABasicAnimation(keyPath: "position"); a.fromValue = l.position; a.duration = 0.18
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.frame = target
                l.add(a, forKey: "slide")
            } else { l.frame = target }
        }
        placeFrame(animated: move)
        CATransaction.commit()
        needsDisplay = true
    }

    /// While a drag is going the other cells make room: the dragged buddy's gap is where it would land.
    private func displaced(_ i: Int, _ path: String) -> NSRect {
        guard dragging, let dp = dragPath, let from = paths.firstIndex(of: dp) else { return slot(i) }
        let to = dropIndex()
        var shown = paths.filter { $0 != dp }
        shown.insert(dp, at: min(to, shown.count))
        _ = from
        return slot(shown.firstIndex(of: path) ?? i)
    }
    private func dropIndex() -> Int {
        let x = dragPoint.x
        let n = max(paths.count, 1)
        var best = 0, bestD = CGFloat.greatestFiniteMagnitude
        for i in 0..<n { let d = abs(slot(i).midX - x); if d < bestD { bestD = d; best = i } }
        return best
    }

    private func placeFrame(animated: Bool) {
        guard let cur = app.spritePath, let i = paths.firstIndex(of: cur) else { frameLayer.isHidden = true; return }
        frameLayer.isHidden = false
        let r = slot(i)
        frameLayer.frame = layerRect(r)
        frameLayer.path = CGPath(roundedRect: CGRect(origin: .zero, size: r.size).insetBy(dx: 1.25, dy: 1.25), cornerWidth: 9, cornerHeight: 9, transform: nil)
        if animated, let prev = lastFrameX, prev != r.minX {
            let a = CABasicAnimation(keyPath: "position.x"); a.fromValue = prev + r.width / 2; a.duration = 0.18
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            frameLayer.add(a, forKey: "slide")
        }
        lastFrameX = r.minX
    }
    private var lastFrameX: CGFloat?

    private func updateBadges() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSAttributedString(string: "QUICK SWAP", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: Theme.inkSoft, .kern: 0.8])
            .draw(at: NSPoint(x: 14, y: 12))
        let name: String = {
            if let h = hover, h < paths.count { return spriteDisplayName(paths[h]) }
            return app.spritePath.map { spriteDisplayName($0) } ?? ""
        }()
        let right = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.inkFaint])
        let region = NSRect(x: bounds.width / 2 - 20, y: 12, width: bounds.width / 2 + 20 - 14, height: 14)
        let rw = min(right.size().width, region.width)
        right.draw(with: NSRect(x: region.maxX - rw, y: region.minY, width: rw, height: region.height), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
        for i in 0..<cellCount where i >= paths.count {
            let c = slot(i), path = NSBezierPath(roundedRect: c, xRadius: 9, yRadius: 9)
            (hover == i ? NSColor.white.withAlphaComponent(0.6) : NSColor.white.withAlphaComponent(0.25)).setFill(); path.fill()
            Theme.inkFaint.setStroke(); path.lineWidth = 1.5; path.setLineDash([5, 4], count: 2, phase: 0); path.stroke()
            let r = c.width * 0.18
            Theme.inkSoft.setFill()
            NSRect(x: c.midX - r, y: c.midY - 1.5, width: 2 * r, height: 3).fill(); NSRect(x: c.midX - 1.5, y: c.midY - r, width: 3, height: 2 * r).fill()
        }
        if let f = focusIndex, f < cellCount, window?.firstResponder === self {   // keyboard focus ring
            let ring = NSBezierPath(roundedRect: slot(f).insetBy(dx: -2.5, dy: -2.5), xRadius: 11, yRadius: 11)
            NSColor.keyboardFocusIndicatorColor.setStroke(); ring.lineWidth = 2; ring.stroke()
        }
        if commandHeld, let h = hover, h < paths.count {   // Cmd-1…6 badge
            let c = slot(h), b = NSRect(x: c.midX - 8, y: c.maxY - 18, width: 16, height: 16)
            NSColor(white: 0.12, alpha: 0.82).setFill(); NSBezierPath(ovalIn: b).fill()
            NSAttributedString(string: "\(h + 1)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.white]).draw(at: NSPoint(x: b.midX - 3, y: b.minY + 1))
        }
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) { hover = index(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover = nil }
    override func resetCursorRects() { for i in 0..<cellCount { addCursorRect(slot(i), cursor: .pointingHand) } }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        if event.modifierFlags.contains(.control) { showMenu(event); return }
        let p = convert(event.locationInWindow, from: nil)
        downPoint = p; dragging = false; dragPath = nil
        if let i = index(at: p), i < paths.count { dragPath = paths[i]; dragFrom = i }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let dp = dragPath, let l = cellLayers[dp] else { return }
        let p = convert(event.locationInWindow, from: nil)
        if !dragging {
            guard abs(p.x - downPoint.x) + abs(p.y - downPoint.y) > 5 else { return }
            dragging = true
            CATransaction.begin(); CATransaction.setDisableActions(true); l.zPosition = 10; l.shadowOpacity = 0.3; l.shadowRadius = 5; l.masksToBounds = false
            CATransaction.commit()
        }
        dragPoint = p
        let s = slot(dragFrom)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.frame = layerRect(NSRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height))
        CATransaction.commit()
        syncCells(animated: true)
        NSCursor.closedHand.set()
    }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        defer { dragPath = nil; dragging = false }
        if dragging, let dp = dragPath {
            let outside = !bounds.insetBy(dx: -4, dy: -4).contains(p)
            if let l = cellLayers[dp] { CATransaction.begin(); CATransaction.setDisableActions(true); l.zPosition = 0; l.shadowOpacity = 0; l.masksToBounds = true; CATransaction.commit() }
            if outside { remove(dp) } else {
                let before = paths
                var list = paths.filter { $0 != dp }
                list.insert(dp, at: min(dropIndex(), list.count))
                app.setQuickSwaps(list); paths = app.quickSwaps
                if before != paths { announceOrder(dp) }
            }
            dragging = false
            syncCells(animated: true)
            return
        }
        guard let i = index(at: p) else { return }
        if i >= paths.count { onAdd?(); return }
        swap(to: paths[i])
    }
    override func rightMouseDown(with event: NSEvent) { showMenu(event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func swap(to path: String) {
        onSwap?(path)
        syncCells(animated: true)
    }

    private func announceOrder(_ path: String) { if let i = paths.firstIndex(of: path) { setAccessibilityValue("\(spriteDisplayName(path)) is now number \(i + 1)") } }

    /// Cmd-1…6 (called by the panel).
    func swapToSlot(_ n: Int) -> Bool {
        guard n >= 0, n < paths.count else { return false }
        swap(to: paths[n]); return true
    }

    // MARK: Menu, remove, toast

    private func showMenu(_ event: NSEvent) {
        guard let i = index(at: convert(event.locationInWindow, from: nil)), i < paths.count else { return }
        let path = paths[i]
        var holders: [MenuAction] = []
        let m = NSMenu(); m.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
            let h = MenuAction(run); holders.append(h)
            let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""); it.target = h; it.isEnabled = enabled; m.addItem(it)
        }
        add("Edit looks…") { [weak self] in self?.onEdit?(path) }
        m.addItem(.separator())
        add("Move left", enabled: i > 0) { [weak self] in self?.move(path, by: -1) }
        add("Move right", enabled: i < paths.count - 1) { [weak self] in self?.move(path, by: 1) }
        m.addItem(.separator())
        add("Remove from Quick Swap") { [weak self] in self?.remove(path) }
        objc_setAssociatedObject(self, &Self.menuKey, holders, .OBJC_ASSOCIATION_RETAIN)
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }
    private static var menuKey = 0

    private func move(_ path: String, by d: Int) {
        guard let i = paths.firstIndex(of: path), paths.indices.contains(i + d) else { return }
        var l = paths; l.swapAt(i, i + d)
        app.setQuickSwaps(l); paths = app.quickSwaps
        announceOrder(path)
        syncCells(animated: true)
    }

    /// Removes a buddy and offers Undo (which puts it back where it was).
    func remove(_ path: String) {
        let before = paths
        app.removeQuickSwap(path); paths = app.quickSwaps
        syncCells(animated: true)
        toast("Removed \(spriteDisplayName(path))", undo: { [weak self] in
            guard let self else { return }
            self.app.setQuickSwaps(before); self.paths = self.app.quickSwaps; self.syncCells(animated: true); self.onChanged?()
        })
        onChanged?()
    }
    var onChanged: (() -> Void)?   // the panel refreshes the pin star

    /// A slim note over the bottom of the card for 4 seconds (one one-shot work item), with an Undo link when there is one.
    func toast(_ text: String, undo: (() -> Void)? = nil) {
        toastWork?.cancel()
        toastView.show(text: text, undo: undo.map { u in { [weak self] in self?.hideToast(); u() } })
        toastView.frame = NSRect(x: 12, y: bounds.height - 12 - 24, width: bounds.width - 24, height: 24)
        toastView.isHidden = false
        let w = DispatchWorkItem { [weak self] in self?.hideToast() }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
        setAccessibilityValue(text)
    }
    private func hideToast() { toastWork?.cancel(); toastWork = nil; toastView.isHidden = true }

    // MARK: Keyboard

    override func becomeFirstResponder() -> Bool { if focusIndex == nil { focusIndex = 0 }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }
    override func keyDown(with event: NSEvent) {
        let f = focusIndex ?? 0
        switch event.keyCode {
        case 123: focusIndex = max(f - 1, 0)                       // left
        case 124: focusIndex = min(f + 1, cellCount - 1)           // right
        case 36, 49, 76: if f < paths.count { swap(to: paths[f]) } else { onAdd?() }   // return, space, enter
        default: super.keyDown(with: event)
        }
    }
}

/// The note over the Quick Swap card: dark pill, white text, an Undo link.
final class QuickToast: NSView {
    private let label = NSTextField(labelWithString: "")
    private let undoLink = NSTextField(labelWithString: "Undo")
    private var undo: (() -> Void)?
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.14, alpha: 0.92).cgColor
        layer?.cornerRadius = 12
        label.font = .systemFont(ofSize: 12, weight: .medium); label.textColor = .white; label.lineBreakMode = .byTruncatingTail
        undoLink.font = .systemFont(ofSize: 12, weight: .bold); undoLink.textColor = NSColor(srgbRed: 1, green: 0.62, blue: 0.58, alpha: 1)
        addSubview(label); addSubview(undoLink)
        setAccessibilityElement(true)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(text: String, undo: (() -> Void)?) {
        self.undo = undo
        label.stringValue = text; undoLink.isHidden = undo == nil
        setAccessibilityLabel(text + (undo == nil ? "" : ", Undo available"))
        needsLayout = true
    }
    override func layout() {
        super.layout()
        undoLink.sizeToFit()
        let uw = undo == nil ? 0 : undoLink.frame.width + 14
        label.frame = NSRect(x: 12, y: 4, width: bounds.width - 24 - uw, height: 16)
        undoLink.frame.origin = NSPoint(x: bounds.width - 12 - undoLink.frame.width, y: 4)
    }
    override func resetCursorRects() { if undo != nil { addCursorRect(undoLink.frame.insetBy(dx: -6, dy: -4), cursor: .pointingHand) } }
    override func mouseUp(with event: NSEvent) { if undo != nil, undoLink.frame.insetBy(dx: -8, dy: -6).contains(convert(event.locationInWindow, from: nil)) { undo?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
