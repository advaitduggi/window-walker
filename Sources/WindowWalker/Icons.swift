import AppKit

/// What the menu bar pokeball shows: full colour while the sprite is out, greyed out when it is home or the app is off ("an
/// empty ball"), and full colour with a "z" while it sleeps.
enum BallState { case home, out, asleep }

/// Pokeball drawn in code (macOS has no pokeball emoji). Scales from the 18 pt menu bar size
/// down to the small "selected" marker in the sprite rows.
func pokeballIcon(side: CGFloat = 18, state: BallState = .out, alert: Bool = false, bolt: Bool = false) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
        guard let logo = (state == .home ? BallLogo.grey : BallLogo.color) else { return true }
        let k = side / 18
        NSGraphicsContext.current?.cgContext.interpolationQuality = .none   // crisp pixel art
        NSGraphicsContext.current?.cgContext.draw(logo, in: r.insetBy(dx: 0.5 * k, dy: 0.5 * k))
        if alert {   // a tiny red "!" badge: something hurt, open the panel to see what
            let d = 8 * k, box = NSRect(x: r.maxX - d, y: r.maxY - d, width: d, height: d)
            NSColor.white.setFill(); NSBezierPath(ovalIn: box.insetBy(dx: -1 * k, dy: -1 * k)).fill()
            NSColor(red: 0.92, green: 0.15, blue: 0.15, alpha: 1).setFill(); NSBezierPath(ovalIn: box).fill()
            let bang = NSAttributedString(string: "!", attributes: [.font: NSFont.systemFont(ofSize: 7 * k, weight: .heavy), .foregroundColor: NSColor.white])
            let sz = bang.size(); bang.draw(at: NSPoint(x: box.midX - sz.width / 2, y: box.midY - sz.height / 2))
        }
        if bolt, let b = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil) {   // Stay awake: a small yellow bolt, bottom left
            let d = 9 * k, box = NSRect(x: r.minX - 0.5 * k, y: r.minY - 0.5 * k, width: d, height: d)
            let dark = b.withSymbolConfiguration(.init(pointSize: 9.5 * k, weight: .black).applying(.init(paletteColors: [NSColor(white: 0.1, alpha: 1)])))
            let gold = b.withSymbolConfiguration(.init(pointSize: 8 * k, weight: .heavy).applying(.init(paletteColors: [NSColor(srgbRed: 1, green: 0.78, blue: 0, alpha: 1)])))
            for (img, grow) in [(dark, 0), (gold, 0)] as [(NSImage?, CGFloat)] { if let img { img.draw(in: NSRect(x: box.midX - img.size.width / 2 + grow, y: box.midY - img.size.height / 2, width: img.size.width, height: img.size.height)) } }
        }
        if state == .asleep {   // a little "z" on the lid
            let ink = NSColor(white: 0.12, alpha: 1)
            let z = NSAttributedString(string: "z", attributes: [
                .font: NSFont.boldSystemFont(ofSize: 9 * k), .foregroundColor: NSColor.white,
                .strokeColor: ink, .strokeWidth: -4])
            z.draw(at: NSPoint(x: r.maxX - 8.5 * k, y: r.maxY - 11.5 * k))
        }
        return true
    }
    img.isTemplate = false
    img.accessibilityDescription = state == .asleep ? "Pokéball, sleeping" : "Pokéball"
    return img
}
