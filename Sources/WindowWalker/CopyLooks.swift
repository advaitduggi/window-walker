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

    /// Copies `looks` (`[animation key: (size, height, sideways)]`) onto each target. Returns how many animations were copied in all.
    @discardableResult
    func copyLooks(_ looks: [String: (size: Double, offset: Double, dx: Double)], to targets: [String]) -> Int {
        var copied = 0
        var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
        for t in targets {
            let has = animationKeys(of: t)
            var mine = all[t] ?? [:]
            for (k, l) in looks where has.contains(k) {
                var v = mine[k] ?? [l.size, l.offset, Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale), 2, walker.bubbleFlip ? 1 : 0, 0]
                while v.count < 8 { v.append(0) }
                v[0] = l.size; v[1] = l.offset; v[7] = l.dx
                mine[k] = v; copied += 1
            }
            all[t] = mine
            if let w = looks["walk"] {   // the walk's size and height are the buddy's own
                if t == spritePath { setSize(w.size); setOffset(w.offset) }
                else {
                    var st = defaults.dictionary(forKey: "spriteSettings") as? [String: [String: Any]] ?? [:]
                    var s = storedSettings(for: t) ?? SpriteSettings(speed: defaultSpeed, size: w.size, offset: w.offset, animation: 1, flip: isFlipped(t), wander: false)
                    s.size = w.size; s.offset = w.offset
                    st[t] = s.dictionary; defaults.set(st, forKey: "spriteSettings")
                }
            }
        }
        defaults.set(all, forKey: "variantLooks")
        if let p = spritePath, targets.contains(p) { reloadSprite(); installPack(p); walker.restartWalk() }
        return copied
    }
}

/// The popover behind "Copy look to…": a search box and a list of Pokémon to tick.
final class CopyLooksView: NSView, NSSearchFieldDelegate {
    private let search = NSSearchField()
    private let scroll = NSScrollView()
    private let list = FlippedView()
    private var entries: [(path: String, name: String)] = []
    private var picked: Set<String> = []
    private let count = NSTextField(labelWithString: "")
    var onCopy: (([String]) -> Void)?

    init(entries: [(path: String, name: String)]) {
        self.entries = entries
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 380))
        let head = NSTextField(labelWithString: "Copy size and height to:")
        head.font = .systemFont(ofSize: 12, weight: .semibold); head.frame = NSRect(x: 12, y: 346, width: 236, height: 16)
        addSubview(head)
        search.placeholderString = "Search"; search.frame = NSRect(x: 12, y: 316, width: 236, height: 24); search.delegate = self
        addSubview(search)
        scroll.frame = NSRect(x: 8, y: 48, width: 244, height: 262)
        scroll.documentView = list; scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
        addSubview(scroll)
        count.font = .systemFont(ofSize: 11); count.textColor = .secondaryLabelColor; count.frame = NSRect(x: 12, y: 14, width: 120, height: 16)
        addSubview(count)
        let go = NSButton(title: "Copy", target: self, action: #selector(copy(_:))); go.bezelStyle = .rounded; go.frame = NSRect(x: 176, y: 8, width: 76, height: 28)
        addSubview(go)
        let allBtn = NSButton(title: "All shown", target: self, action: #selector(selectShown)); allBtn.bezelStyle = .rounded; allBtn.frame = NSRect(x: 100, y: 8, width: 76, height: 28)
        allBtn.font = .systemFont(ofSize: 11)
        addSubview(allBtn)
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var shown: [(path: String, name: String)] {
        let q = search.stringValue.lowercased()
        return q.isEmpty ? entries : entries.filter { $0.name.lowercased().contains(q) }
    }
    private func rebuild() {
        list.subviews.forEach { $0.removeFromSuperview() }
        let items = Array(shown.prefix(250))
        for (i, e) in items.enumerated() {
            let b = NSButton(checkboxWithTitle: e.name, target: self, action: #selector(toggle(_:)))
            b.state = picked.contains(e.path) ? .on : .off; b.identifier = NSUserInterfaceItemIdentifier(e.path)
            b.frame = NSRect(x: 6, y: CGFloat(i) * 22, width: 216, height: 20)
            list.addSubview(b)
        }
        list.frame = NSRect(x: 0, y: 0, width: 232, height: CGFloat(items.count) * 22)
        count.stringValue = "\(picked.count) chosen"
    }
    @objc private func toggle(_ b: NSButton) { guard let id = b.identifier?.rawValue else { return }; if b.state == .on { picked.insert(id) } else { picked.remove(id) }; count.stringValue = "\(picked.count) chosen" }
    @objc private func selectShown() { for e in shown.prefix(250) { picked.insert(e.path) }; rebuild() }
    @objc private func copy(_ s: Any?) { guard !picked.isEmpty else { return }; onCopy?(Array(picked)) }
    func controlTextDidChange(_ obj: Notification) { rebuild() }
}
