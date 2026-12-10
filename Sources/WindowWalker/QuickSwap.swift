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
/// between cells and Return swaps. Pinning happens from the header's star or the buddy list's stars. Removals and pins say so in the header line
/// (right of QUICK SWAP) for 4 seconds, with an Undo link when there is one; nothing is ever drawn over the cells.
///
/// Geometry: the view is flipped and layer-backed, and `cellHost` is geometry-flipped, so every cell, the red frame and the dragged tile use the
/// same top-down rectangles as `slot(_:)` (no conversion).
final class QuickSwapView: PanelCard {
    static let height: CGFloat = 34 + 57 + 12   // header line + one square cell (see `slot`) + bottom margin
    private unowned let app: AppDelegate
    var onSwap: ((String) -> Void)?
    var onAdd: (() -> Void)?
    var onEdit: ((String) -> Void)?   // open the settings window on this buddy without putting it on the bar
    var onChanged: (() -> Void)?      // the panel refreshes the pin star
    private var paths: [String] = []
    private var cellLayers: [String: CALayer] = [:]
    private let frameLayer = CAShapeLayer()       // the red frame round the buddy that is out; it slides
    private let cellHost = CALayer()
    private let hostView = QuickHostView()
    private let headerText = QuickHeaderText()
    private var hover: Int? { didSet { if hover != oldValue { needsDisplay = true; refreshHeader() } } }
    private var focusIndex: Int? { didSet { needsDisplay = true } }
    private var commandHeld = false { didSet { if commandHeld != oldValue { needsDisplay = true } } }
    private var flagsMonitor: Any?
    private var images: [String: CGImage] = [:]
    // drag state
    private var dragPath: String?, dragFrom = 0, grab = NSPoint.zero, downPoint = NSPoint.zero, dragging = false
    private var dragShadow: CALayer?
    private var lastDrop = 0, dragCenterX: CGFloat = 0, outside = false
    // header message
    private var message: (text: String, undo: (() -> Void)?)?
    private var messageWork: DispatchWorkItem?
    private var animate: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(app: AppDelegate, width: CGFloat) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        wantsLayer = true
        paths = app.quickSwaps
        // The cells live in a LAYER-HOSTING subview: AppKit never touches a hosted layer's geometry, so the flip is ours alone and the layers are
        // top-down on every macOS, window or not (a layer-backed view's backing layer is flipped or not depending on when AppKit gets to it).
        cellHost.isGeometryFlipped = true
        hostView.frame = bounds
        hostView.layer = cellHost
        hostView.wantsLayer = true
        hostView.autoresizingMask = [.width, .height]
        cellHost.frame = bounds
        addSubview(hostView)
        frameLayer.fillColor = nil; frameLayer.strokeColor = ToggleControl.ballRed.cgColor; frameLayer.lineWidth = 2.5
        frameLayer.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()]
        cellHost.addSublayer(frameLayer)
        headerText.frame = NSRect(x: bounds.width / 2 - 20, y: 8, width: bounds.width / 2 + 20 - 14, height: 22)
        headerText.onUndo = { [weak self] in self?.runUndo() }
        addSubview(headerText)
        refreshHeader()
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

    func refresh() { paths = app.quickSwaps; syncCells(animated: true); needsDisplay = true; refreshHeader() }

    private var cellCount: Int { AppDelegate.quickSwapMax }   // six squares always there; the empty ones show a plus
    private func slot(_ i: Int) -> NSRect {   // squares sharing the full width: 12 pt insets, 6 pt gaps, top at 34
        let inset: CGFloat = 12, gap: CGFloat = 6, n = CGFloat(cellCount)
        let side = (bounds.width - 2 * inset - (n - 1) * gap) / n
        return NSRect(x: inset + CGFloat(i) * (side + gap), y: 34, width: side, height: side)
    }
    private func center(_ r: NSRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    private func index(at p: NSPoint) -> Int? { (0..<cellCount).first { slot($0).insetBy(dx: -3, dy: -3).contains(p) } }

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

    /// Moves a layer to `target` (centre point), sliding when asked (and Reduce Motion is off).
    private func place(_ l: CALayer, _ target: CGPoint, slide: Bool, duration: CFTimeInterval = 0.18) {
        let from = l.presentation()?.position ?? l.position
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.position = target
        CATransaction.commit()
        guard slide, animate, from != target else { return }
        let a = CABasicAnimation(keyPath: "position"); a.fromValue = from; a.toValue = target; a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        l.add(a, forKey: "slide")
    }

    /// One layer per buddy in its slot and the red frame on the one that is out. Slides when `animated`.
    private func syncCells(animated: Bool) {
        for (path, l) in cellLayers where !paths.contains(path) { l.removeFromSuperlayer(); cellLayers[path] = nil }
        for (i, path) in paths.enumerated() {
            let r = slot(i)
            if cellLayers[path] == nil {
                let l = CALayer(); l.cornerRadius = 9; l.cornerCurve = .continuous; l.masksToBounds = true
                l.magnificationFilter = .nearest; l.contentsGravity = .resizeAspectFill
                l.borderColor = Theme.cardStroke.cgColor; l.borderWidth = 1
                l.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
                l.contents = square(path)
                l.backgroundColor = NSColor.white.withAlphaComponent(0.5).cgColor
                l.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "opacity": NSNull()]   // only our own animations run
                l.bounds = CGRect(origin: .zero, size: r.size)
                l.position = center(r)
                cellHost.insertSublayer(l, below: frameLayer)
                cellLayers[path] = l
            }
            if dragging, path == dragPath { continue }
            place(cellLayers[path]!, center(r), slide: animated)
        }
        placeFrame(animated: animated)
        needsDisplay = true
    }

    private func placeFrame(animated: Bool) {
        guard let cur = app.spritePath, let i = paths.firstIndex(of: cur) else { frameLayer.isHidden = true; lastFrameX = nil; return }
        frameLayer.isHidden = false
        let r = slot(i)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        frameLayer.bounds = CGRect(origin: .zero, size: r.size)
        frameLayer.path = CGPath(roundedRect: frameLayer.bounds.insetBy(dx: 1.25, dy: 1.25), cornerWidth: 9, cornerHeight: 9, transform: nil)
        frameLayer.position = center(r)
        CATransaction.commit()
        if animated, animate, let prev = lastFrameX, prev != r.midX {
            let a = CABasicAnimation(keyPath: "position.x"); a.fromValue = prev; a.toValue = r.midX; a.duration = 0.18
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            frameLayer.add(a, forKey: "slide")
        }
        lastFrameX = r.midX
    }
    private var lastFrameX: CGFloat?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSAttributedString(string: "QUICK SWAP", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: Theme.inkSoft, .kern: 0.8])
            .draw(at: NSPoint(x: 14, y: 12))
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
    }

    // MARK: Header line

    /// The right-hand text: a message (with Undo) while one is active, else the hovered or current buddy's name.
    private func refreshHeader() {
        if let m = message { headerText.set(text: m.text, undo: m.undo != nil, fade: animate); return }
        headerText.set(text: "", undo: false, fade: false)   // the buddy's name is on the hero card; only messages appear here
    }

    /// Says something in the header line for 4 seconds (one one-shot work item; a new message replaces the old). Undo is optional.
    func toast(_ text: String, undo: (() -> Void)? = nil) {
        messageWork?.cancel()
        message = (text, undo)
        refreshHeader()
        let w = DispatchWorkItem { [weak self] in self?.endMessage() }
        messageWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
        setAccessibilityValue(text)
    }
    private func endMessage() {
        messageWork?.cancel(); messageWork = nil; message = nil
        refreshHeader()
    }
    private func runUndo() { guard let u = message?.undo else { return }; endMessage(); u() }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard message?.undo != nil else { return nil }
        return [NSAccessibilityCustomAction(name: "Undo") { [weak self] in self?.runUndo(); return true }]
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        hover = index(at: convert(event.locationInWindow, from: nil))
        toolTip = hover.flatMap { $0 < paths.count ? spriteDisplayName(paths[$0]) : nil }   // the name lives in the tooltip, not the header
    }
    override func mouseExited(with event: NSEvent) { hover = nil }
    override func resetCursorRects() { for i in 0..<cellCount { addCursorRect(slot(i), cursor: .pointingHand) } }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        if event.modifierFlags.contains(.control) { showMenu(event); return }
        let p = convert(event.locationInWindow, from: nil)
        downPoint = p; dragging = false; dragPath = nil
        if let i = index(at: p), i < paths.count { dragPath = paths[i]; dragFrom = i; grab = NSPoint(x: p.x - slot(i).minX, y: p.y - slot(i).minY) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dp = dragPath, let l = cellLayers[dp] else { return }
        let p = convert(event.locationInWindow, from: nil)
        let s = slot(dragFrom)
        if !dragging {
            guard abs(p.x - downPoint.x) + abs(p.y - downPoint.y) > 5 else { return }
            dragging = true; lastDrop = dragFrom; outside = false
            l.removeAllAnimations()   // a leftover slide would fight the manual position
            CATransaction.begin(); CATransaction.setDisableActions(true)
            // The cell keeps its rounded mask and hairline; the lift shadow lives on a separate rounded layer just below it.
            let sh = CALayer(); sh.bounds = CGRect(origin: .zero, size: s.size); sh.position = l.position
            sh.cornerRadius = 9; sh.cornerCurve = .continuous; sh.backgroundColor = NSColor.black.withAlphaComponent(0.001).cgColor
            sh.shadowColor = NSColor.black.cgColor; sh.shadowOpacity = 0.3; sh.shadowRadius = 5; sh.shadowOffset = CGSize(width: 0, height: 2)
            sh.shadowPath = CGPath(roundedRect: sh.bounds, cornerWidth: 9, cornerHeight: 9, transform: nil)
            sh.actions = ["position": NSNull(), "transform": NSNull(), "opacity": NSNull()]
            cellHost.insertSublayer(sh, below: l)
            dragShadow = sh
            l.zPosition = 10; sh.zPosition = 9
            l.transform = CATransform3DMakeScale(1.04, 1.04, 1); sh.transform = l.transform
            CATransaction.commit()
            NSCursor.closedHand.push()
        }
        // The tile keeps its spot under the pointer; x stays inside the card, y may follow within about 40 pt (pulling it out removes it).
        let ox = min(max(p.x - grab.x, 4), bounds.width - s.width - 4)
        let oy = min(max(p.y - grab.y, s.minY - 40), s.minY + 40)
        dragCenterX = ox + s.width / 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.position = CGPoint(x: ox + s.width / 2, y: oy + s.height / 2)
        dragShadow?.position = l.position
        CATransaction.commit()
        let drop = dropIndex()
        if drop != lastDrop { lastDrop = drop; layoutNeighbours(animated: true) }
        let out = !bounds.insetBy(dx: -4, dy: -4).contains(p)
        if out != outside {
            outside = out
            CATransaction.begin(); CATransaction.setDisableActions(true); l.opacity = out ? 0.55 : 1; dragShadow?.opacity = out ? 0.55 : 1; CATransaction.commit()
        }
    }

    /// The slot nearest the dragged tile's centre.
    private func dropIndex() -> Int {
        let n = max(paths.count, 1)
        var best = 0, bestD = CGFloat.greatestFiniteMagnitude
        for i in 0..<n { let d = abs(slot(i).midX - dragCenterX); if d < bestD { bestD = d; best = i } }
        return best
    }

    /// The others make room: they slide to where they would be with the dragged buddy at `lastDrop`.
    private func layoutNeighbours(animated: Bool) {
        guard let dp = dragPath else { return }
        var order = paths.filter { $0 != dp }
        order.insert(dp, at: min(lastDrop, order.count))
        for (i, path) in order.enumerated() where path != dp {
            if let l = cellLayers[path] { place(l, center(slot(i)), slide: animated) }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if dragging, let dp = dragPath {
            NSCursor.pop()
            let wasOutside = outside
            dragging = false; dragPath = nil; outside = false
            let l = cellLayers[dp]
            if wasOutside { settle(l, to: nil); remove(dp); return }
            let before = paths
            var list = paths.filter { $0 != dp }
            list.insert(dp, at: min(lastDrop, list.count))
            app.setQuickSwaps(list); paths = app.quickSwaps
            if before != paths, let i = paths.firstIndex(of: dp) { setAccessibilityValue("\(spriteDisplayName(dp)) is now number \(i + 1)") }
            settle(l, to: paths.firstIndex(of: dp).map { center(slot($0)) })
            for (i, path) in paths.enumerated() where path != dp { if let o = cellLayers[path] { place(o, center(slot(i)), slide: true) } }
            placeFrame(animated: true)
            needsDisplay = true
            return
        }
        dragPath = nil
        guard let i = index(at: p) else { return }
        if i >= paths.count { onAdd?(); return }
        swap(to: paths[i])
    }

    /// The dropped tile settles into its slot with one short animation (none with Reduce Motion).
    private func settle(_ l: CALayer?, to target: CGPoint?) {
        guard let l else { return }
        let from = l.position
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let target { l.position = target }
        l.transform = CATransform3DIdentity; l.zPosition = 0; l.opacity = 1
        dragShadow?.removeFromSuperlayer(); dragShadow = nil
        CATransaction.commit()
        guard animate, let target else { return }
        let a = CABasicAnimation(keyPath: "position"); a.fromValue = from; a.toValue = target; a.duration = 0.12
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.add(a, forKey: "settle")
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func swap(to path: String) {
        onSwap?(path)
        syncCells(animated: true)
    }

    /// Cmd-1…6 (called by the panel).
    func swapToSlot(_ n: Int) -> Bool {
        guard n >= 0, n < paths.count else { return false }
        swap(to: paths[n]); return true
    }

    // MARK: Menu and remove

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
        setAccessibilityValue("\(spriteDisplayName(path)) is now number \(i + d + 1)")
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

/// The right-hand text of the Quick Swap header: a buddy name, or a message followed by a red Undo. A short cross-fade on this view only.
final class QuickHeaderText: NSView {
    var onUndo: (() -> Void)?
    private var text = "", hasUndo = false
    private var undoRect: NSRect = .zero
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    func set(text: String, undo: Bool, fade: Bool) {
        guard text != self.text || undo != hasUndo else { return }
        if fade { let t = CATransition(); t.type = .fade; t.duration = 0.12; layer?.add(t, forKey: "fade") }
        self.text = text; hasUndo = undo
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    override func draw(_ dirtyRect: NSRect) {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let body: NSColor = hasUndo ? Theme.inkSoft : Theme.inkFaint
        let undoStr = NSAttributedString(string: "Undo", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: ToggleControl.ballRed])
        let uw = hasUndo ? ceil(undoStr.size().width) + 8 : 0
        let avail = bounds.width - uw
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: body, .paragraphStyle: para])
        let w = min(ceil(a.size().width), avail)
        let total = w + uw
        let x0 = bounds.width - total
        a.draw(with: NSRect(x: x0, y: 4, width: w, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if hasUndo { undoStr.draw(at: NSPoint(x: x0 + w + 8, y: 4)); undoRect = NSRect(x: x0 + w + 2, y: 0, width: ceil(undoStr.size().width) + 12, height: bounds.height) } else { undoRect = .zero }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { hasUndo && undoRect.contains(convert(point, from: superview)) ? self : nil }
    override func resetCursorRects() { if hasUndo { addCursorRect(undoRect, cursor: .pointingHand) } }
    override func mouseUp(with event: NSEvent) { if hasUndo, undoRect.contains(convert(event.locationInWindow, from: nil)) { onUndo?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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

/// Hosts the Quick Swap cell layers (layer-hosting, see `QuickSwapView.init`); events pass through to the card.
final class QuickHostView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
