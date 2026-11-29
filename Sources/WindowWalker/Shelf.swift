import AppKit

/// The pokéball shelf: drop files, links or text on the menu bar ball and they wait on the Shelf page until you drag them out into
/// any app (or tap one to copy it). Files are kept by reference, never copied. Nothing runs while it sits there: it is a small
/// list in the preferences, shown on a panel page that exists only while the panel is open.
struct ShelfItem: Equatable {
    enum Kind: String { case file, link, text }
    let id = UUID()
    let kind: Kind
    let value: String      // a file path, a URL, or the text
    let added: Date

    static let limit = 30
    static let textLimit = 4000

    var fileURL: URL? { kind == .file ? URL(fileURLWithPath: value) : nil }
    var exists: Bool { kind != .file || FileManager.default.fileExists(atPath: value) }

    var title: String {
        switch kind {
        case .file: return URL(fileURLWithPath: value).lastPathComponent
        case .link: return URL(string: value).map { ($0.host ?? "") + ($0.path == "/" ? "" : $0.path) } ?? value
        case .text: return String(value.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces).prefix(60) ?? "")
        }
    }
    var detail: String {
        switch kind {
        case .file:
            let url = URL(fileURLWithPath: value)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }
            let s = size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
            return [s, url.deletingLastPathComponent().lastPathComponent].compactMap { $0 }.joined(separator: " · ")
        case .link: return "Link"
        case .text: return "Text · \(value.count) characters"
        }
    }
    var icon: NSImage {
        let img: NSImage
        switch kind {
        case .file: img = NSWorkspace.shared.icon(forFile: value)
        case .link: img = NSImage(systemSymbolName: "link", accessibilityDescription: nil) ?? NSImage()
        case .text: img = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: nil) ?? NSImage()
        }
        img.size = NSSize(width: 28, height: 28)
        return img
    }
    /// What goes on the pasteboard when it is dragged out or copied.
    var writer: NSPasteboardWriting {
        switch kind {
        case .file: return URL(fileURLWithPath: value) as NSURL
        case .link: return (URL(string: value) ?? URL(fileURLWithPath: "/")) as NSURL
        case .text: return value as NSString
        }
    }

    /// Everything shelf-worthy on a pasteboard: files first, else links, else text.
    static func read(from pb: NSPasteboard) -> [ShelfItem] {
        let now = Date()
        if let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            return files.map { ShelfItem(kind: .file, value: $0.path, added: now) }
        }
        if let links = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
            let web = links.filter { ["http", "https", "mailto"].contains($0.scheme?.lowercased() ?? "") }
            if !web.isEmpty { return web.map { ShelfItem(kind: .link, value: $0.absoluteString, added: now) } }
        }
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return [ShelfItem(kind: .text, value: String(s.prefix(textLimit)), added: now)]
        }
        return []
    }

    // MARK: Persistence (one array in the preferences; defensive, like every stored setting)

    static let key = "shelf"
    static func load(_ defaults: UserDefaults = .standard) -> [ShelfItem] {
        guard let raw = defaults.array(forKey: key) as? [[String: Any]] else { return [] }
        return raw.prefix(limit).compactMap { d in
            guard let k = (d["kind"] as? String).flatMap(Kind.init), let v = d["value"] as? String, !v.isEmpty, v.count <= textLimit + 8192 else { return nil }
            return ShelfItem(kind: k, value: v, added: (d["added"] as? Date) ?? Date())
        }.filter(\.exists)
    }
    static func save(_ items: [ShelfItem], _ defaults: UserDefaults = .standard) {
        defaults.set(items.map { ["kind": $0.kind.rawValue, "value": $0.value, "added": $0.added] as [String: Any] }, forKey: key)
    }
}

extension AppDelegate {
    /// Puts things on the shelf (newest first, no duplicates, at most 30) and the buddy acknowledges it.
    func shelfAdd(_ items: [ShelfItem]) {
        guard !items.isEmpty else { return }
        for item in items.reversed() {
            shelf.removeAll { $0.kind == item.kind && $0.value == item.value }
            shelf.insert(item, at: 0)
        }
        if shelf.count > ShelfItem.limit { shelf.removeLast(shelf.count - ShelfItem.limit) }
        ShelfItem.save(shelf)
        if enabled { walker.emote(Bubble.awareness(.downloaded), duration: 2, tier: .normal) }   // the tray with a tick: got it
        panel.reload()
    }

    func shelfRemove(_ id: UUID) {
        shelf.removeAll { $0.id == id }
        ShelfItem.save(shelf)
        panel.reload()
    }

    func shelfClear() {
        shelf = []
        ShelfItem.save(shelf)
        panel.reload()
    }

    /// Drops things that were deleted from disk since they were shelved.
    func shelfPrune() { shelf.removeAll { !$0.exists } }

    /// The Shelf page.
    func shelfPage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        shelfPrune()
        if shelf.isEmpty {
            b.hint("Drop files, links or text on the pokéball in the menu bar. They wait here until you drag them out.")
        } else {
            b.hint("Drag an item into any app, or tap it to copy.")
            for item in shelf {
                b.add(ShelfRowView(item: item, width: width,
                                   remove: { [weak self] in self?.shelfRemove(item.id) }))
            }
            b.gap(4)
            b.action("Clear Shelf", symbol: "trash", tint: .secondaryLabelColor) { [weak self] in self?.shelfClear() }
        }
        return b.finish()
    }
}

/// One shelved thing: icon, name, detail and a remove button. Dragging it out hands the file / link / text to the drop target;
/// a plain tap copies it.
final class ShelfRowView: NSView, NSDraggingSource {
    static let height: CGFloat = 46
    override var isFlipped: Bool { true }
    private let item: ShelfItem
    private let detailLabel = NSTextField(labelWithString: "")
    private var downAt: NSPoint?
    private var dragging = false
    private var hover = false { didSet { needsDisplay = true } }

    init(item: ShelfItem, width: CGFloat, remove: @escaping () -> Void) {
        self.item = item
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        let icon = NSImageView(frame: NSRect(x: 16, y: (Self.height - 28) / 2, width: 28, height: 28))
        icon.image = item.icon
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        let x = addRemoveButton(width: width, action: remove)
        let name = NSTextField(labelWithString: item.title)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        name.frame = NSRect(x: 54, y: 6, width: x - 54, height: 17)
        detailLabel.stringValue = item.detail
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.frame = NSRect(x: 54, y: 24, width: x - 54, height: 15)
        [name, detailLabel].forEach(addSubview)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(item.title)
        toolTip = "Drag into an app, or tap to copy"
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The × button at the right edge; returns the x where the text must stop.
    private func addRemoveButton(width: CGFloat, action: @escaping () -> Void) -> CGFloat {
        let size: CGFloat = 22
        let button = ShelfRemoveButton(frame: NSRect(x: width - 16 - size, y: (Self.height - size) / 2, width: size, height: size), action: action)
        button.autoresizingMask = [.minXMargin]
        addSubview(button)
        return button.frame.minX - 8
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hover else { return }
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 10, yRadius: 10).fill()
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { downAt = event.locationInWindow; dragging = false }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt, !dragging, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
        dragging = true
        let drag = NSDraggingItem(pasteboardWriter: item.writer)
        drag.setDraggingFrame(NSRect(x: 12, y: 8, width: 30, height: 30), contents: item.icon)
        beginDraggingSession(with: [drag], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downAt = nil }
        guard !dragging, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([item.writer])
        detailLabel.stringValue = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            self.detailLabel.stringValue = self.item.detail
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

private final class ShelfRemoveButton: NSView {
    private let action: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    init(frame: NSRect, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Remove from shelf")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        if hover { NSColor.labelColor.withAlphaComponent(0.1).setFill(); NSBezierPath(ovalIn: bounds).fill() }
        NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold).applying(.init(paletteColors: [.secondaryLabelColor])))?
            .draw(in: bounds.insetBy(dx: 6, dy: 6))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { action() } }
    override func accessibilityPerformPress() -> Bool { action(); return true }
}
