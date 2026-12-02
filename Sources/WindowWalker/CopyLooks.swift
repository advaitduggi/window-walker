import AppKit

/// "Copy look to…": the size, stand height and sideways place of every animation of this Pokémon go to the Pokémon you choose.
/// An animation the target does not have is skipped; animations only the target has keep their own look. Direction and bubble stay the
/// target's (a new entry starts on the side view with the bar's bubble).
extension AppDelegate {
    /// The animation keys a buddy really has (the studio's names: `walk`, the moods, `x:<Extra>`; a plain sprite has walk and sleep).
    func animationKeys(of path: String) -> Set<String> {
        let moods = packVariants(of: path)
        if moods.isEmpty { return ["walk", "sleep"] }
        var keys: Set<String> = ["walk"]
        for s in moods.keys { keys.insert(s.rawValue) }
        for n in packExtras(for: path).keys where n != "Hop" && n != "Charge" { keys.insert("x:" + n) }
        return keys
    }

    /// The art file of an animation of a buddy (nil when it has none, or when it is only a rotated walk picture).
    func animationFile(of path: String, _ key: String) -> String? {
        if key == "walk" { return path }
        if key.hasPrefix("x:") { return packExtras(for: path)[String(key.dropFirst(2))] }
        return PackState(rawValue: key).flatMap { packVariants(of: path)[$0] }
    }

    /// Where the drawn part of a picture's first frame starts and ends, as fractions of its height from the top (nil if nothing is drawn).
    func firstFrameBounds(_ file: String) -> (top: Double, bottom: Double)? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary),
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let px = { ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height)); return ctx.data?.assumingMemoryBound(to: UInt8.self) }() else { return nil }
        var lo = Int.max, hi = -1
        for y in 0..<img.height { for x in 0..<img.width where px[(y * img.width + x) * 4 + 3] > 8 { lo = min(lo, y); hi = max(hi, y); break } }
        guard hi >= lo else { return nil }   // memory row 0 is the picture's top row
        let h = Double(img.height)
        return (top: Double(lo) / h, bottom: Double(hi + 1) / h)
    }

    /// Copies `looks` (`[animation key: (size, height, sideways)]`) of the buddy at `source` onto each target. For every animation both have, the
    /// target is sized so the drawn part of its first picture is as tall as the source's and stood so the bottoms line up (the feet are what
    /// matters); if that pushes the top above the menu bar, it comes down just far enough to fit. Returns how many animations were copied in all.
    @discardableResult
    func copyLooks(_ looks: [String: (size: Double, offset: Double, dx: Double)], from source: String, barHeight: Double, to targets: [String]) -> Int {
        var copied = 0
        var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
        for t in targets {
            let has = animationKeys(of: t)
            var mine = all[t] ?? [:]
            for (k, l) in looks where has.contains(k) {
                var v = mine[k] ?? [l.size, l.offset, Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale), 2, walker.bubbleFlip ? 1 : 0, 0]
                while v.count < 8 { v.append(0) }
                v[0] = l.size; v[1] = l.offset; v[7] = l.dx
                if let sf = animationFile(of: source, k), let tf = animationFile(of: t, k), let sb = firstFrameBounds(sf), let tb = firstFrameBounds(tf), tb.bottom > tb.top, sb.bottom > sb.top {
                    // the drawn height of the source (points) and of the target at the same size
                    let sHeight = (sb.bottom - sb.top) * l.size
                    var size = sHeight / (tb.bottom - tb.top)
                    size = min(max(size, sizeRange.lowerBound), sizeRange.upperBound)
                    var offset = l.offset + (1 - sb.bottom) * l.size - (1 - tb.bottom) * size   // the bottoms line up
                    let top = offset + (1 - tb.top) * size
                    if top > barHeight { offset -= top - barHeight }   // the head would be cut off: lower it as far as needed
                    v[0] = size; v[1] = min(max(offset, offsetRange.lowerBound), offsetRange.upperBound)
                }
                mine[k] = v; copied += 1
            }
            all[t] = mine
            if let w = looks["walk"] {   // the walk's size and height are the buddy's own
                if t == spritePath { setSize(mine["walk"]?[0] ?? w.size); setOffset(mine["walk"]?[1] ?? w.offset) }
                else {
                    var st = defaults.dictionary(forKey: "spriteSettings") as? [String: [String: Any]] ?? [:]
                    var s = storedSettings(for: t) ?? SpriteSettings(speed: defaultSpeed, size: w.size, offset: w.offset, animation: 1, flip: isFlipped(t), wander: false)
                    s.size = mine["walk"]?[0] ?? w.size; s.offset = mine["walk"]?[1] ?? w.offset
                    st[t] = s.dictionary; defaults.set(st, forKey: "spriteSettings")
                }
            }
        }
        defaults.set(all, forKey: "variantLooks")
        if let p = spritePath, targets.contains(p) { reloadSprite(); installPack(p); walker.restartWalk() }
        return copied
    }
}

/// The popover behind "Copy look to…", in the studio's pixel look: a search box and a list of Pokémon (portrait, name, the folder it lives in,
/// a tick box) to choose. Two buddies can share a name when they live in different folders, so the folder is shown.
final class CopyLooksView: NSView, NSTextFieldDelegate {
    struct Entry { let path: String; let name: String; let folder: String }
    private static let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
    private static let plum = NSColor(srgbRed: 0.30, green: 0.21, blue: 0.25, alpha: 1)
    private static let cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
    private var entries: [Entry] = []
    private var picked: Set<String> = []
    private let search = NSTextField()
    private let scroll = NSScrollView()
    private let list = FlippedView()
    private let go = PixelButton(title: "COPY")
    private let allShown = PixelButton(title: "ALL SHOWN")
    private var rows: [String: CopyRow] = [:]
    var onCopy: (([String]) -> Void)?
    override var isFlipped: Bool { true }

    init(entries: [Entry]) {
        self.entries = entries
        super.init(frame: NSRect(x: 0, y: 0, width: 288, height: 420))
        search.isBordered = false; search.drawsBackground = false; search.focusRingType = .none
        search.font = .monospacedSystemFont(ofSize: 12, weight: .bold); search.textColor = Self.ink
        search.placeholderString = "SEARCH"; search.delegate = self
        search.frame = NSRect(x: 18, y: 41, width: 252, height: 20)
        addSubview(search)
        scroll.frame = NSRect(x: 12, y: 76, width: 264, height: 288)
        scroll.documentView = list; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        addSubview(scroll)
        go.frame = NSRect(x: 288 - 12 - 92, y: 374, width: 92, height: 32); go.tip = "Copy: gives the chosen Pokémon this one's looks."
        go.onTap = { [weak self] in guard let self, !self.picked.isEmpty else { return }; self.onCopy?(Array(self.picked)) }
        allShown.frame = NSRect(x: 12, y: 374, width: 112, height: 32)
        allShown.onTap = { [weak self] in guard let self else { return }; for e in self.shown.prefix(300) { self.picked.insert(e.path) }; self.rebuild() }
        addSubview(go); addSubview(allShown)
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Self.ink.setFill(); PixelShape.block(bounds, notch: 4).fill()
        Self.plum.setFill(); PixelShape.block(bounds.insetBy(dx: 3, dy: 3), notch: 3).fill()
        let t = NSAttributedString(string: "COPY LOOK TO", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .heavy), .foregroundColor: Self.cream])
        t.draw(at: NSPoint(x: 16, y: 14))
        let n = NSAttributedString(string: "\(picked.count) CHOSEN", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy), .foregroundColor: Self.cream.withAlphaComponent(0.7)])
        n.draw(at: NSPoint(x: bounds.width - 16 - n.size().width, y: 17))
        Self.cream.setFill(); PixelShape.block(NSRect(x: 12, y: 36, width: 264, height: 30), notch: 3).fill()   // the search box
    }

    private var shown: [Entry] {
        let q = search.stringValue.lowercased()
        return q.isEmpty ? entries : entries.filter { $0.name.lowercased().contains(q) || $0.folder.lowercased().contains(q) }
    }
    private func rebuild() {
        list.subviews.forEach { $0.removeFromSuperview() }
        rows = [:]
        let items = Array(shown.prefix(300))
        for (i, e) in items.enumerated() {
            let r = CopyRow(entry: e, on: picked.contains(e.path))
            r.frame = NSRect(x: 0, y: CGFloat(i) * 48, width: 258, height: 44)
            r.onTap = { [weak self, weak r] in
                guard let self, let r else { return }
                if self.picked.contains(e.path) { self.picked.remove(e.path) } else { self.picked.insert(e.path) }
                r.on = self.picked.contains(e.path); self.needsDisplay = true
            }
            list.addSubview(r); rows[e.path] = r
        }
        list.frame = NSRect(x: 0, y: 0, width: 258, height: CGFloat(items.count) * 48)
        needsDisplay = true
    }
    func controlTextDidChange(_ obj: Notification) { rebuild() }
}

private final class CopyRow: NSView {
    override var isFlipped: Bool { true }
    let entry: CopyLooksView.Entry
    var on: Bool { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?
    private var picture: CGImage? { didSet { needsDisplay = true } }
    private var hover = false { didSet { needsDisplay = true } }
    init(entry: CopyLooksView.Entry, on: Bool) {
        self.entry = entry; self.on = on
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        let url = URL(fileURLWithPath: entry.path)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let img = portraitImage(for: url) ?? previewImage(for: url)
            DispatchQueue.main.async { self?.picture = img }
        }
        setAccessibilityElement(true); setAccessibilityRole(.checkBox); setAccessibilityLabel("\(entry.name), \(entry.folder)")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), cream = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        ink.setFill(); PixelShape.block(bounds, notch: 3).fill()
        (on ? ToggleControl.ballRed : NSColor(srgbRed: 0.40, green: 0.29, blue: 0.34, alpha: hover ? 1 : 0.9)).setFill(); PixelShape.block(bounds.insetBy(dx: 2, dy: 2), notch: 2).fill()
        let box = NSRect(x: 7, y: 6, width: 32, height: 32)
        ink.withAlphaComponent(0.35).setFill(); NSBezierPath(rect: box).fill()
        if let img = picture {
            let sc = min(box.width / CGFloat(img.width), box.height / CGFloat(img.height))
            let sz = NSSize(width: CGFloat(img.width) * sc, height: CGFloat(img.height) * sc)
            NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                .draw(in: NSRect(x: box.midX - sz.width / 2, y: box.midY - sz.height / 2, width: sz.width, height: sz.height), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        }
        let name = NSAttributedString(string: entry.name.uppercased(), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .heavy), .foregroundColor: cream])
        name.draw(in: NSRect(x: 48, y: 8, width: bounds.width - 48 - 34, height: 14))
        let folder = NSAttributedString(string: entry.folder.uppercased(), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy), .foregroundColor: cream.withAlphaComponent(0.65)])
        folder.draw(in: NSRect(x: 48, y: 25, width: bounds.width - 48 - 34, height: 12))
        let tick = NSRect(x: bounds.width - 26, y: 13, width: 18, height: 18)   // the tick box
        ink.setFill(); PixelShape.block(tick, notch: 2).fill()
        (on ? cream : NSColor(srgbRed: 0.30, green: 0.21, blue: 0.25, alpha: 1)).setFill(); PixelShape.block(tick.insetBy(dx: 2, dy: 2), notch: 1).fill()
        if on { ToggleControl.ballRed.setFill(); NSRect(x: tick.minX + 5, y: tick.minY + 5, width: 8, height: 8).fill() }
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
