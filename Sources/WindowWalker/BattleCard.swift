import AppKit

/// What the battle box under the wild Pokémon shows. The box is a plain function of this: the controller changes it, the box redraws.
struct BattleBoxState: Equatable {
    struct Gauge: Equatable { var name: String; var hp: Int; var maxHP: Int; var shiny = false }
    struct MoveChoice: Equatable { var name: String; var type: String; var signature: Bool; var preview: String? = nil }   // preview: the animation file the move plays
    var wild: Gauge
    var types: [String]
    var you: Gauge? = nil                 // nil = not fighting yet: the slim strip
    var moves: [MoveChoice] = []
    var balls: [(ball: Ball, count: Int)] = []
    var message = ""
    var legendary = false
    var busy = false                      // a turn is playing: no choices
    var fallen = false                    // the last chance: catch it or let it go
    var dodge = false                     // the wild one is about to strike: DODGE
    var aiming = false                    // the catch ring is closing: THROW
    var best: [Ball: Int] = [:]           // percent with the best timing
    var odds: [Ball: Int] = [:]           // percent, per ball
    static func == (a: BattleBoxState, b: BattleBoxState) -> Bool {
        a.wild == b.wild && a.legendary == b.legendary && a.types == b.types && a.you == b.you && a.moves == b.moves && a.message == b.message && a.busy == b.busy && a.fallen == b.fallen && a.odds == b.odds && a.dodge == b.dodge && a.aiming == b.aiming && a.best == b.best
            && a.balls.map { "\($0.ball.rawValue)\($0.count)" } == b.balls.map { "\($0.ball.rawValue)\($0.count)" }
    }
}

enum BattleAction: Equatable { case fight, run, move(Int), ball(Ball), dodge, throwNow }

/// The box: a slim strip (name, HP, FIGHT, RUN) until you fight, then HP bars, a message line, four moves and your balls. Clicking it makes it
/// the key window, and only then do the keys work: 1-4 moves, B ball, R run.
final class BattleCardView: NSView {
    private static let retroInk = NSColor(srgbRed: 0.16, green: 0.12, blue: 0.16, alpha: 1)
    private static let cream = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.89, alpha: 1)
    private static let shade = NSColor(srgbRed: 0.78, green: 0.76, blue: 0.66, alpha: 1)
    private static let red = NSColor(srgbRed: 0.82, green: 0.22, blue: 0.20, alpha: 1)
    private static let gold = NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1)
    static let pointerH: CGFloat = 6

    var state: BattleBoxState { didSet { if state != oldValue { apply() } } }
    var onAction: ((BattleAction) -> Void)?
    var onResize: (() -> Void)?            // the box changed size: the window follows, its top staying under the bar
    var pointerX: CGFloat = 20             // where the wild Pokémon stands, in the box's coordinates
    private var hover: BattleAction? { didSet { if hover != oldValue { needsDisplay = true; playPreview() } } }
    private var clips: [String: Clip] = [:]     // the move animations, decoded once while the box lives
    private var player: CALayer?
    private var pressed: BattleAction?

    static func size(for s: BattleBoxState) -> NSSize {
        if s.you == nil { return NSSize(width: max(PixelText.width(s.wild.name, 1.5) + 12, 96) + 16 + 92, height: 36 + pointerH) }
        // While a turn plays there is nothing to pick: only the bars and the message (plus the one big button for a dodge or a throw).
        return NSSize(width: 256, height: (s.dodge || s.aiming ? 108 : s.busy ? 60 : 146) + pointerH)
    }

    init(state: BattleBoxState) {
        self.state = state
        super.init(frame: NSRect(origin: .zero, size: Self.size(for: state)))
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        let size = Self.size(for: state)
        if size != frame.size { setFrameSize(size); onResize?() }
        describe()
        if state.busy { hover = nil }
        pulse()
        needsDisplay = true
    }

    /// Where every choice is, in the view's coordinates.
    private func buttons() -> [(BattleAction, NSRect)] {
        guard state.you != nil else {
            return [(.fight, NSRect(x: bounds.width - 92, y: 3, width: 48, height: 30)), (.run, NSRect(x: bounds.width - 43, y: 3, width: 40, height: 30))]
        }
        let big = NSRect(x: bounds.width / 2 - 60, y: 14, width: 120, height: 34)
        if state.dodge { return [(.dodge, big)] }
        if state.aiming { return [(.throwNow, big)] }
        guard !state.busy else { return [] }
        var out: [(BattleAction, NSRect)] = []
        let owned = state.balls.filter { $0.count > 0 }
        if state.fallen {   // the balls take the moves' place
            for (i, b) in owned.prefix(3).enumerated() { out.append((.ball(b.ball), NSRect(x: 6 + CGFloat(i) * 82, y: 34, width: 80, height: 34))) }
        } else {
            for i in state.moves.indices.prefix(4) { out.append((.move(i), NSRect(x: 6 + CGFloat(i % 2) * 123, y: 62 - CGFloat(i / 2) * 25, width: 121, height: 23))) }
            var x: CGFloat = 6
            for b in owned.prefix(3) { out.append((.ball(b.ball), NSRect(x: x, y: 6, width: 62, height: 26))); x += 64 }
        }
        out.append((.run, NSRect(x: bounds.width - 56, y: 8, width: 50, height: 20)))
        return out
    }

    private func describe() {
        var text = "Wild \(state.wild.name), level 50, \(state.types.joined(separator: " and ")), \(state.wild.hp) of \(state.wild.maxHP) HP\(state.wild.shiny ? ", shiny" : "")"
        if let you = state.you { text += ". Your \(you.name), \(you.hp) of \(you.maxHP) HP. \(state.message)" }
        setAccessibilityLabel(text)
        let kids: [NSAccessibilityElement] = buttons().map { action, rect in
            let e = NSAccessibilityElement()
            e.setAccessibilityRole(.button); e.setAccessibilityParent(self); e.setAccessibilityFrameInParentSpace(rect)
            switch action {
            case .fight: e.setAccessibilityLabel("Fight")
            case .run: e.setAccessibilityLabel(state.fallen ? "Let go" : "Run")
            case .move(let i): e.setAccessibilityLabel("\(state.moves[i].name), \(state.moves[i].type) move, key \(i + 1)")
            case .dodge: e.setAccessibilityLabel("Dodge, space")
            case .throwNow: e.setAccessibilityLabel("Throw now, space")
            case .ball(let b): e.setAccessibilityLabel("Throw \(b.rawValue) ball\(state.odds[b].map { ", \($0) percent" } ?? "")")
            }
            return e
        }
        setAccessibilityChildren(kids)
        if !state.message.isEmpty { NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: state.message]) }
    }

    // MARK: Drawing

    private func bar(_ g: BattleBoxState.Gauge, in r: NSRect) {
        Self.retroInk.setFill(); r.fill()
        let share = g.maxHP > 0 ? max(0, min(1, CGFloat(g.hp) / CGFloat(g.maxHP))) : 0
        (share > 0.5 ? NSColor(srgbRed: 0.30, green: 0.78, blue: 0.42, alpha: 1) : share > 0.2 ? Self.gold : Self.red).setFill()
        NSRect(x: r.minX + 1, y: r.minY + 1, width: (r.width - 2) * share, height: r.height - 2).fill()
    }

    private func choice(_ label: String, _ rect: NSRect, _ action: BattleAction, px: CGFloat = 1.5, chip: NSColor? = nil) {
        if hover == action || pressed == action { Self.shade.withAlphaComponent(pressed == action ? 0.8 : 0.45).setFill(); PixelShape.block(rect, notch: 2).fill() }
        var x = rect.minX + 3
        if let chip { Self.retroInk.setFill(); NSRect(x: x, y: rect.midY - 4, width: 8, height: 8).fill(); chip.setFill(); NSRect(x: x + 1, y: rect.midY - 3, width: 6, height: 6).fill(); x += 11 }
        else { PixelText.draw("▶", at: NSPoint(x: x, y: rect.midY - 3.5 * px), px: px == 1 ? 1 : 1.5, color: Self.red); x += px == 1 ? 8 : 11 }
        PixelText.draw(label, at: NSPoint(x: x, y: rect.midY - 3.5 * px), px: px, color: Self.retroInk)
    }

    #if SELFTEST
    func testHover(_ i: Int) -> String { hover = .move(i); return "hover=\(i) playing=\(player?.animation(forKey: "play") != nil) preview=\(state.moves.indices.contains(i) ? (state.moves[i].preview as NSString?)?.lastPathComponent ?? "-" : "-")" }
    #endif

    // MARK: Move previews (the first picture of the move's animation; it plays while the pointer is on the button)

    private struct Clip { var frames: [CGImage]; var delays: [Double]; var still: CGImage }

    /// Every picture cropped to the box that holds all of them, so the preview is big and does not jitter.
    private func clip(_ file: String) -> Clip? {
        if let c = clips[file] { return c }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil) else { return nil }
        var frames: [CGImage] = [], delays: [Double] = [], bounds: CGRect?, firstBounds: CGRect?
        for i in 0..<min(CGImageSourceGetCount(src), 60) {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            let p = (CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            frames.append(img); delays.append(max((p?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1, 0.03))
            if let r = Self.opaque(img) { bounds = bounds.map { $0.union(r) } ?? r; if firstBounds == nil { firstBounds = r } }
        }
        guard let box = bounds else { return nil }
        // The still is the first picture cut close (big); playing keeps one box for every picture, so a lunge does not jitter.
        let cut = frames.compactMap { $0.cropping(to: box) }
        guard cut.count == delays.count, let still = frames.first?.cropping(to: firstBounds ?? box) else { return nil }
        let c = Clip(frames: cut, delays: delays, still: still)
        clips[file] = c
        return c
    }

    private static func opaque(_ img: CGImage) -> CGRect? {   // top-left origin, as CGImage.cropping wants it
        let w = img.width, h = img.height
        guard w > 0, h > 0, w <= 1024, h <= 1024, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return nil }
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where data[(y * w + x) * 4 + 3] > 20 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    private func previewRect(_ button: NSRect, _ frame: CGImage) -> NSRect {
        let box = NSRect(x: button.minX + 2, y: button.minY + 1, width: 21, height: 21)
        let s = min(box.width / CGFloat(frame.width), box.height / CGFloat(frame.height))
        let size = NSSize(width: CGFloat(frame.width) * s, height: CGFloat(frame.height) * s)
        return NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
    }

    private func moveChoice(_ m: BattleBoxState.MoveChoice, _ rect: NSRect, _ action: BattleAction) {
        if hover == action || pressed == action { Self.shade.withAlphaComponent(pressed == action ? 0.8 : 0.45).setFill(); PixelShape.block(rect, notch: 2).fill() }
        if let f = m.preview, let c = clip(f), let cg = NSGraphicsContext.current?.cgContext {
            if !(hover == action && player != nil) {
                cg.saveGState(); cg.interpolationQuality = .none; cg.draw(c.still, in: previewRect(rect, c.still)); cg.restoreGState()
            }
        } else { PixelText.draw("▶", at: NSPoint(x: rect.minX + 8, y: rect.midY - 5), px: 1.5, color: Self.red) }
        Pokedex.color(forType: m.type).setFill(); NSRect(x: rect.minX + 26, y: rect.minY + 4, width: rect.width - 34, height: 2).fill()   // the type, as a line under the name
        PixelText.draw(String(PixelText.clean(m.name).prefix(14)), at: NSPoint(x: rect.minX + 26, y: rect.minY + 9), px: 1, color: Self.retroInk)
        if m.signature { PixelText.draw("✦", at: NSPoint(x: rect.maxX - 7, y: rect.maxY - 9), px: 1, color: Self.gold, shadow: Self.retroInk) }
    }

    private func playPreview() {
        player?.removeFromSuperlayer(); player = nil
        guard case .move(let i)? = hover, !state.busy, state.moves.indices.contains(i), let f = state.moves[i].preview, let c = clip(f), c.frames.count > 1,
              let rect = buttons().first(where: { $0.0 == hover })?.1, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let root = layer else { return }
        let l = CALayer()
        l.frame = previewRect(rect, c.frames[0]); l.contents = c.frames[0]; l.magnificationFilter = .nearest
        let total = c.delays.reduce(0, +)
        var t = 0.0, keys: [NSNumber] = []
        for d in c.delays { keys.append(NSNumber(value: t / total)); t += d }
        keys.append(1)
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = c.frames; a.keyTimes = keys; a.calculationMode = .discrete; a.duration = total; a.repeatCount = .infinity
        l.add(a, forKey: "play")
        root.addSublayer(l); player = l
    }

    override func draw(_ dirtyRect: NSRect) {
        let body = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - Self.pointerH)
        Self.retroInk.setFill(); PixelShape.block(body, notch: 3).fill()
        Self.cream.setFill(); PixelShape.block(body.insetBy(dx: 1.5, dy: 1.5), notch: 2).fill()
        Self.retroInk.setFill()
        let p = min(max(pointerX, 14), bounds.width - 14)
        for i in 0..<3 { let w = CGFloat(3 - i) * 4; NSRect(x: p - w / 2, y: body.maxY + CGFloat(i) * 2, width: w, height: 2).fill() }
        (state.legendary ? Self.gold : Self.red).setFill(); NSRect(x: 4, y: 1.5, width: body.width - 8, height: 2).fill()
        if state.legendary { NSRect(x: 4, y: body.maxY - 3.5, width: body.width - 8, height: 2).fill() }

        guard let you = state.you else {   // the slim strip
            PixelText.draw(state.wild.name, at: NSPoint(x: 9, y: 19), px: 1.5, color: Self.retroInk)
            if state.wild.shiny { PixelText.draw("✦", at: NSPoint(x: 12 + PixelText.width(state.wild.name, 1.5), y: 19), px: 1.5, color: Self.gold, shadow: Self.retroInk) }
            PixelText.draw("LV50", at: NSPoint(x: 9, y: 8), px: 1, color: Self.retroInk)
            var x: CGFloat = 36
            for t in state.types { Self.retroInk.setFill(); NSRect(x: x, y: 8, width: 7, height: 7).fill(); Pokedex.color(forType: t).setFill(); NSRect(x: x + 1, y: 9, width: 5, height: 5).fill(); x += 9 }
            bar(state.wild, in: NSRect(x: x + 3, y: 9, width: max(bounds.width - 102 - x - 3, 20), height: 5))
            Self.shade.setFill(); NSRect(x: bounds.width - 96, y: 7, width: 1, height: body.height - 13).fill()
            choice("FIGHT", NSRect(x: bounds.width - 92, y: 3, width: 48, height: 30), .fight, px: 1)
            choice("RUN", NSRect(x: bounds.width - 43, y: 3, width: 40, height: 30), .run, px: 1)
            return
        }
        // The two HP rows.
        for (g, y, label) in [(state.wild, body.maxY - 16, "WILD"), (you, body.maxY - 30, "YOU")] {
            PixelText.draw(label, at: NSPoint(x: 8, y: y), px: 1, color: Self.red)
            PixelText.draw(String(PixelText.clean(g.name).prefix(12)), at: NSPoint(x: 34, y: y), px: 1, color: Self.retroInk)
            if g.shiny { PixelText.draw("✦", at: NSPoint(x: 110, y: y), px: 1, color: Self.gold, shadow: Self.retroInk) }
            bar(g, in: NSRect(x: 120, y: y, width: 82, height: 7))
            let n = "\(g.hp)/\(g.maxHP)"
            PixelText.draw(n, at: NSPoint(x: bounds.width - 8 - PixelText.width(n, 1), y: y), px: 1, color: Self.retroInk)
        }
        Self.shade.setFill(); NSRect(x: 6, y: body.maxY - 38, width: bounds.width - 12, height: 1).fill()
        PixelText.draw(String(PixelText.clean(state.message).prefix(26)), at: NSPoint(x: 8, y: body.maxY - 52), px: 1.5, color: Self.retroInk)
        if !state.busy || state.dodge || state.aiming { Self.shade.setFill(); NSRect(x: 6, y: body.maxY - 57, width: bounds.width - 12, height: 1).fill() }
        if state.dodge || state.aiming, let (action, rect) = buttons().first {
            Self.retroInk.setFill(); PixelShape.block(rect, notch: 3).fill()
            (state.dodge ? Self.gold : Self.red).setFill(); PixelShape.block(rect.insetBy(dx: 2, dy: 2), notch: 2).fill()
            let label = action == .dodge ? "DODGE!" : "THROW!"
            PixelText.draw(label, at: NSPoint(x: rect.midX - PixelText.width(label, 2) / 2, y: rect.midY - 7), px: 2, color: state.dodge ? Self.retroInk : .white)
            PixelText.draw("SPACE", at: NSPoint(x: rect.midX - PixelText.width("SPACE", 1) / 2, y: rect.minY - 10), px: 1, color: Self.retroInk)
            return
        }
        guard !state.busy else { return }
        if state.fallen { PixelText.draw("CATCH IT?", at: NSPoint(x: 8, y: 76), px: 1, color: Self.red) }
        for (action, rect) in buttons() {
            switch action {
            case .move(let i):
                let m = state.moves[i]
                moveChoice(m, rect, action)
                if m.signature { PixelText.draw("✦", at: NSPoint(x: rect.maxX - 8, y: rect.midY - 3.5), px: 1, color: Self.gold, shadow: Self.retroInk) }
            case .ball(let b):
                let n = state.balls.first { $0.ball == b }?.count ?? 0
                let label = b == .poke ? "BALL" : b == .great ? "GREAT" : b == .ultra ? "ULTRA" : "MSTR"
                choice("\(label) \(n)", NSRect(x: rect.minX, y: rect.midY - 1, width: rect.width, height: rect.height / 2 + 1), action, px: 1)
                if let odds = state.odds[b] { PixelText.draw(state.best[b].map { $0 > odds ? "\(odds)-\($0)%" : "\(odds)%" } ?? "\(odds)%", at: NSPoint(x: rect.minX + 11, y: rect.minY + 3), px: 1, color: odds >= 50 ? NSColor(srgbRed: 0.13, green: 0.50, blue: 0.24, alpha: 1) : Self.retroInk) }
                if hover == action || pressed == action { Self.retroInk.setFill(); NSRect(x: rect.minX + 4, y: rect.minY, width: rect.width - 8, height: 1).fill() }
            case .run: choice(state.fallen ? "LET GO" : "RUN", rect, action, px: 1)
            case .fight, .dodge, .throwNow: break
            }
        }
    }

    // MARK: Input

    private func action(at event: NSEvent) -> BattleAction? { let p = convert(event.locationInWindow, from: nil); return buttons().first { $0.1.contains(p) }?.0 }
    override func mouseMoved(with event: NSEvent) { hover = action(at: event); (hover == nil ? NSCursor.arrow : NSCursor.pointingHand).set() }
    override func mouseExited(with event: NSEvent) { hover = nil; pressed = nil; NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) { window?.makeKey(); window?.makeFirstResponder(self); pressed = action(at: event); needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        let hit = action(at: event), was = pressed
        pressed = nil; needsDisplay = true
        if let hit, hit == was { onAction?(hit) }
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func keyDown(with event: NSEvent) {
        let choices = buttons().map(\.0)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "1", "2", "3", "4":
            let i = Int(event.charactersIgnoringModifiers!)! - 1
            if choices.contains(.move(i)) { onAction?(.move(i)) }
        case "b": if choices.contains(.throwNow) { onAction?(.throwNow) } else if let b = choices.first(where: { if case .ball = $0 { return true }; return false }) { onAction?(b) }
        case "r": if choices.contains(.run) { onAction?(.run) }
        case "f": if choices.contains(.fight) { onAction?(.fight) }
        case " ": if choices.contains(.dodge) { onAction?(.dodge) } else if choices.contains(.throwNow) { onAction?(.throwNow) }
        default: super.keyDown(with: event)
        }
    }

    private var lowPulse: CALayer?
    /// The wild one's bar throbs red while it is under a quarter.
    private func pulse() {
        let low = state.you != nil && state.wild.hp > 0 && state.wild.hp * 4 < state.wild.maxHP
        if !low { lowPulse?.removeFromSuperlayer(); lowPulse = nil; return }
        if let l = lowPulse { l.frame.origin.y = bounds.height - Self.pointerH - 17; return }
        guard let root = layer else { return }
        let body = bounds.height - Self.pointerH
        let l = CALayer()
        l.frame = CGRect(x: 119, y: body - 17, width: 84, height: 9)
        l.borderColor = Self.red.cgColor; l.borderWidth = 1.5
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [1, 0.2, 1]; a.duration = 0.7; a.repeatCount = .infinity
            l.add(a, forKey: "pulse")
        }
        root.addSublayer(l); lowPulse = l
    }

    /// A caught ball hops into the box's top corner (where the Pokédex keeps it).
    func stowBall() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let root = layer, let art = BallLogo.color else { return }
        let l = CALayer()
        l.contents = art; l.magnificationFilter = .nearest
        l.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
        l.position = CGPoint(x: bounds.width - 14, y: bounds.height - Self.pointerH - 14)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: pointerX, y: bounds.height - 4))
        path.addQuadCurve(to: l.position, control: CGPoint(x: (pointerX + l.position.x) / 2, y: bounds.height / 3))
        let a = CAKeyframeAnimation(keyPath: "position"); a.path = path; a.duration = 0.6
        l.add(a, forKey: "stow")
        root.addSublayer(l)
    }

    private var drain: CALayer?
    /// The last chance's time, as a thin bar running out along the bottom: one linear animation. nil stops it.
    func setDrain(_ seconds: Double?) {
        drain?.removeFromSuperlayer(); drain = nil
        guard let seconds, let root = layer else { return }
        let l = CALayer()
        l.backgroundColor = Self.gold.cgColor
        l.anchorPoint = .zero
        l.position = CGPoint(x: 4, y: 1)
        l.bounds = CGRect(x: 0, y: 0, width: 0, height: 3)
        let a = CABasicAnimation(keyPath: "bounds.size.width")
        a.fromValue = bounds.width - 8; a.toValue = 0; a.duration = seconds
        l.add(a, forKey: "drain")
        root.addSublayer(l); drain = l
    }

    /// The box drops out of the bar in steps. Called once, when it is shown.
    func animateIn() {
        guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let drop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        drop.values = [24, 14, 6, 0]; drop.calculationMode = .discrete; drop.keyTimes = [0, 0.25, 0.5, 0.75, 1]; drop.duration = 0.18
        layer.add(drop, forKey: "drop")
    }
}

/// A panel that can take keys after a click without ever bringing the app forward.
final class BattlePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
