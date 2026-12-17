import AppKit

/// The wild encounter's look, after the old handheld games: a slim name strip that hangs from the bar under the wild Pokémon, a tuft of tall grass it
/// stands in, and a 5x7 pixel font. Everything moving here is a render-server animation; nothing ticks.

/// A 5x7 pixel font for the encounter box (capitals only, like the games).
enum PixelText {
    private static let glyphs: [Character: [UInt8]] = [   // seven rows of five bits, top first
        "A": [14, 17, 17, 31, 17, 17, 17], "B": [30, 17, 17, 30, 17, 17, 30], "C": [14, 17, 16, 16, 16, 17, 14], "D": [30, 17, 17, 17, 17, 17, 30],
        "E": [31, 16, 16, 30, 16, 16, 31], "F": [31, 16, 16, 30, 16, 16, 16], "G": [14, 17, 16, 23, 17, 17, 15], "H": [17, 17, 17, 31, 17, 17, 17],
        "I": [14, 4, 4, 4, 4, 4, 14], "J": [7, 2, 2, 2, 2, 18, 12], "K": [17, 18, 20, 24, 20, 18, 17], "L": [16, 16, 16, 16, 16, 16, 31],
        "M": [17, 27, 21, 21, 17, 17, 17], "N": [17, 25, 25, 21, 19, 19, 17], "O": [14, 17, 17, 17, 17, 17, 14], "P": [30, 17, 17, 30, 16, 16, 16],
        "Q": [14, 17, 17, 17, 21, 18, 13], "R": [30, 17, 17, 30, 20, 18, 17], "S": [15, 16, 16, 14, 1, 1, 30], "T": [31, 4, 4, 4, 4, 4, 4],
        "U": [17, 17, 17, 17, 17, 17, 14], "V": [17, 17, 17, 17, 17, 10, 4], "W": [17, 17, 17, 21, 21, 21, 10], "X": [17, 17, 10, 4, 10, 17, 17],
        "Y": [17, 17, 10, 4, 4, 4, 4], "Z": [31, 1, 2, 4, 8, 16, 31],
        "0": [14, 17, 19, 21, 25, 17, 14], "1": [4, 12, 4, 4, 4, 4, 14], "2": [14, 17, 1, 2, 4, 8, 31], "3": [30, 1, 1, 14, 1, 1, 30],
        "4": [2, 6, 10, 18, 31, 2, 2], "5": [31, 16, 30, 1, 1, 17, 14], "6": [6, 8, 16, 30, 17, 17, 14], "7": [31, 1, 2, 4, 8, 8, 8],
        "8": [14, 17, 17, 14, 17, 17, 14], "9": [14, 17, 17, 15, 1, 2, 12],
        "!": [4, 4, 4, 4, 4, 0, 4], "?": [14, 17, 1, 2, 4, 0, 4], ".": [0, 0, 0, 0, 0, 0, 4], "-": [0, 0, 0, 31, 0, 0, 0], "'": [4, 4, 8, 0, 0, 0, 0],
        ":": [0, 4, 0, 0, 0, 4, 0], " ": [0, 0, 0, 0, 0, 0, 0], "♀": [14, 17, 14, 4, 14, 4, 0], "♂": [7, 3, 13, 18, 18, 12, 0], "✦": [4, 4, 14, 31, 14, 4, 4],
        "▶": [8, 12, 14, 15, 14, 12, 8],
    ]

    /// Capitals without accents, so every species name can be drawn ("Flabébé" -> "FLABEBE").
    static func clean(_ s: String) -> String {
        String(s.replacingOccurrences(of: "’", with: "'").folding(options: .diacriticInsensitive, locale: nil).uppercased().filter { glyphs[$0] != nil })
    }

    static func width(_ s: String, _ px: CGFloat) -> CGFloat { s.isEmpty ? 0 : CGFloat(clean(s).count) * 6 * px - px }

    /// Draws with its lower left corner at `p` (unflipped), `px` points per font pixel.
    static func draw(_ s: String, at p: NSPoint, px: CGFloat, color: NSColor, shadow: NSColor? = nil) {
        var x = p.x
        for ch in clean(s) {
            if let rows = glyphs[ch] {
                for (r, bits) in rows.enumerated() {
                    for c in 0..<5 where bits & (16 >> c) != 0 {
                        let sq = NSRect(x: x + CGFloat(c) * px, y: p.y + CGFloat(6 - r) * px, width: px, height: px)
                        if let shadow { shadow.setFill(); sq.offsetBy(dx: px / 2, dy: -px / 2).fill() }
                        color.setFill(); sq.fill()
                    }
                }
            }
            x += 6 * px
        }
    }
}

private enum Retro {
    static let ink = NSColor(srgbRed: 0.16, green: 0.12, blue: 0.16, alpha: 1)
    static let cream = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.89, alpha: 1)
    static let shade = NSColor(srgbRed: 0.78, green: 0.76, blue: 0.66, alpha: 1)
    static let red = NSColor(srgbRed: 0.82, green: 0.22, blue: 0.20, alpha: 1)
    static let hp = NSColor(srgbRed: 0.30, green: 0.78, blue: 0.42, alpha: 1)
    static let gold = NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1)
}

/// The slim strip under the wild Pokémon: its name, level and HP, its types as two chips of colour, and the choice to run.
final class WildCardView: NSView {
    static let height: CGFloat = 42
    private static let body: CGFloat = 36, runW: CGFloat = 46
    static func width(for species: WildSpecies) -> CGFloat { max(PixelText.width(species.name, 1.5) + 12, 96) + 16 + runW }

    private let species: WildSpecies
    private let shiny: Bool
    private let pointerX: CGFloat      // where the wild Pokémon stands, in the card's coordinates
    private let onRun: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var box: NSRect { NSRect(x: 0, y: 0, width: bounds.width, height: Self.body) }
    private var runRect: NSRect { NSRect(x: bounds.width - Self.runW - 3, y: 3, width: Self.runW, height: Self.body - 6) }

    init(species: WildSpecies, shiny: Bool, pointerX: CGFloat, onRun: @escaping () -> Void) {
        self.species = species; self.shiny = shiny; self.onRun = onRun
        let w = Self.width(for: species)
        self.pointerX = min(max(pointerX, 14), w - 14)
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: Self.height))
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: runRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("A wild \(species.name) appeared. Level 50, \(species.types.joined(separator: " and "))\(shiny ? ", shiny" : "")")
        let run = NSAccessibilityElement()
        run.setAccessibilityRole(.button); run.setAccessibilityLabel("Run"); run.setAccessibilityParent(self)
        run.setAccessibilityFrameInParentSpace(runRect)
        setAccessibilityChildren([run])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        // A small arrow up to the wild Pokémon, then one thin-edged box with a red foot line.
        Retro.ink.setFill(); PixelShape.block(box, notch: 3).fill()
        Retro.cream.setFill(); PixelShape.block(box.insetBy(dx: 1.5, dy: 1.5), notch: 2).fill()
        Retro.ink.setFill()
        for i in 0..<3 { let w = CGFloat(3 - i) * 4; NSRect(x: pointerX - w / 2, y: Self.body + CGFloat(i) * 2, width: w, height: 2).fill() }
        Retro.red.setFill(); NSRect(x: 4, y: 1.5, width: box.width - 8, height: 2).fill()

        PixelText.draw(species.name, at: NSPoint(x: 9, y: 19), px: 1.5, color: Retro.ink)
        if shiny { PixelText.draw("✦", at: NSPoint(x: 12 + PixelText.width(species.name, 1.5), y: 19), px: 1.5, color: Retro.gold, shadow: Retro.ink) }
        PixelText.draw("LV50", at: NSPoint(x: 9, y: 8), px: 1, color: Retro.ink)
        var x: CGFloat = 36
        for t in species.types {   // the types: a chip of colour each (their names are in the accessibility label)
            Retro.ink.setFill(); NSRect(x: x, y: 8, width: 7, height: 7).fill()
            Pokedex.color(forType: t).setFill(); NSRect(x: x + 1, y: 9, width: 5, height: 5).fill()
            x += 9
        }
        let left = bounds.width - Self.runW - 10
        let bar = NSRect(x: x + 3, y: 9, width: max(left - x - 3, 20), height: 5)
        Retro.ink.setFill(); bar.fill()
        Retro.hp.setFill(); bar.insetBy(dx: 1, dy: 1).fill()

        Retro.shade.setFill(); NSRect(x: runRect.minX - 3, y: 7, width: 1, height: Self.body - 13).fill()
        if hover || pressed { Retro.shade.withAlphaComponent(pressed ? 0.8 : 0.4).setFill(); PixelShape.block(runRect, notch: 2).fill() }
        PixelText.draw("▶", at: NSPoint(x: runRect.minX + 5, y: runRect.midY - 5), px: 1.5, color: Retro.red)
        PixelText.draw("RUN", at: NSPoint(x: runRect.minX + 16, y: runRect.midY - 5), px: 1.5, color: Retro.ink)
    }

    /// The strip drops out of the bar in steps and the name types itself. Called once, when it is shown.
    func animateIn() {
        guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        layoutSubtreeIfNeeded(); displayIfNeeded()

        let drop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        drop.values = [24, 14, 6, 0]; drop.calculationMode = .discrete; drop.keyTimes = [0, 0.25, 0.5, 0.75, 1]; drop.duration = 0.18
        layer.add(drop, forKey: "drop")

        // A cream cover over the name shrinks away from the left, one letter at a time.
        let n = PixelText.clean(species.name).count, w = PixelText.width(species.name, 1.5) + 2
        guard n > 0 else { return }
        let cover = CALayer()
        cover.backgroundColor = Retro.cream.cgColor
        cover.anchorPoint = CGPoint(x: 1, y: 0)
        cover.position = CGPoint(x: 9 + w, y: 18)
        cover.bounds = CGRect(x: 0, y: 0, width: 0, height: 13)
        let type = CAKeyframeAnimation(keyPath: "bounds.size.width")
        type.values = (0..<n).map { w - CGFloat($0) * 9 }
        type.keyTimes = (0...n).map { NSNumber(value: Double($0) / Double(n)) }
        type.calculationMode = .discrete
        type.duration = Double(n) * 0.04
        type.beginTime = layer.convertTime(CACurrentMediaTime() + 0.18, from: nil)
        type.fillMode = .backwards
        cover.add(type, forKey: "type")
        layer.addSublayer(cover)
    }

    override func mouseEntered(with event: NSEvent) { hover = true; NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { hover = false; pressed = false; NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) { pressed = runRect.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        let run = pressed && runRect.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if run { onRun() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The wild Pokémon on the bar: standing in a tuft of tall grass, with the flash and rustle of an encounter.
enum WildSpot {
    private static func grass(width: CGFloat) -> CGImage? {
        // One blade cluster, 8 x 5 pixels: dark blades, lighter middles.
        let art = ["..d....d", ".dld..dl", ".dld.dld", "dlldddll", "dddddddd"]
        let px: CGFloat = 1.5, tile = 8 * px, n = max(2, Int((width / tile).rounded(.up)))
        let img = NSImage(size: NSSize(width: CGFloat(n) * tile, height: 5 * px), flipped: false) { _ in
            for t in 0..<n {
                for (r, row) in art.enumerated() {
                    for (c, ch) in row.enumerated() where ch != "." {
                        (ch == "d" ? NSColor(srgbRed: 0.13, green: 0.50, blue: 0.24, alpha: 1) : NSColor(srgbRed: 0.40, green: 0.76, blue: 0.32, alpha: 1)).setFill()
                        NSRect(x: CGFloat(t) * tile + CGFloat(c) * px, y: CGFloat(4 - r) * px, width: px, height: px).fill()
                    }
                }
            }
            return true
        }
        return img.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Adds the picture and the grass to `root` (the little window's layer, `size` big).
    static func build(in root: CALayer, size: NSSize, art: CGImage, mirrored: Bool) {
        let pokemon = CALayer()
        pokemon.frame = CGRect(x: 4, y: 2, width: size.width - 8, height: size.height - 2)
        pokemon.contents = art
        pokemon.contentsGravity = .resizeAspect
        pokemon.magnificationFilter = .nearest
        if mirrored { pokemon.transform = CATransform3DMakeScale(-1, 1, 1) }
        root.addSublayer(pokemon)
        let tuft = CALayer()
        tuft.contents = grass(width: size.width)
        tuft.contentsGravity = .bottom
        tuft.magnificationFilter = .nearest
        tuft.contentsScale = 1
        tuft.frame = CGRect(x: 0, y: 0, width: size.width, height: 7.5)
        tuft.masksToBounds = true
        root.addSublayer(tuft)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let flash = CAKeyframeAnimation(keyPath: "opacity")   // the encounter blink
        flash.values = [0, 1, 0, 1, 0, 1]; flash.calculationMode = .discrete; flash.duration = 0.6
        pokemon.add(flash, forKey: "flash")
        let rustle = CAKeyframeAnimation(keyPath: "position.x")
        rustle.values = [0, -2, 2, -2, 2, 0]; rustle.isAdditive = true; rustle.duration = 0.45; rustle.calculationMode = .discrete
        tuft.add(rustle, forKey: "rustle")
    }
}
