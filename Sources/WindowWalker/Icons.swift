import AppKit

/// What the menu bar pokeball shows: full colour while the sprite is out, greyed out when it is home or the app is off ("an
/// empty ball"), and full colour with a "z" while it sleeps.
enum BallState { case home, out, asleep }

/// Pokeball drawn in code (macOS has no pokeball emoji). Scales from the 18 pt menu bar size
/// down to the small "selected" marker in the sprite rows.
func pokeballIcon(side: CGFloat = 18, state: BallState = .out) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
        let k = side / 18
        let c = r.insetBy(dx: 1.5 * k, dy: 1.5 * k)
        let ink = NSColor(white: 0.12, alpha: 1)
        let home = state == .home
        let red = home ? NSColor(white: 0.58, alpha: 1) : NSColor(red: 0.92, green: 0.15, blue: 0.15, alpha: 1)
        let lower = home ? NSColor(white: 0.9, alpha: 1) : NSColor.white

        let circle = NSBezierPath(ovalIn: c)
        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        lower.setFill(); c.fill()
        red.setFill()
        NSRect(x: c.minX, y: c.midY, width: c.width, height: c.height / 2).fill()
        ink.setFill()
        NSRect(x: c.minX, y: c.midY - 0.9 * k, width: c.width, height: 1.8 * k).fill()
        NSGraphicsContext.restoreGraphicsState()
        ink.setStroke(); circle.lineWidth = 1.3 * k; circle.stroke()
        let b = 5.2 * k
        let button = NSBezierPath(ovalIn: NSRect(x: r.midX - b / 2, y: r.midY - b / 2, width: b, height: b))
        NSColor.white.setFill(); button.fill()
        button.lineWidth = 1.3 * k; button.stroke()
        if state == .asleep {   // a little "z" on the lid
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
