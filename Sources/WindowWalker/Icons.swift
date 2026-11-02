import AppKit

/// What the menu bar pokeball shows: closed (sprite is home, or the app is off), open (the sprite is out), or closed with
/// a "z" (the sprite is asleep).
enum BallState { case closed, open, asleep }

/// Pokeball drawn in code (macOS has no pokeball emoji). Scales from the 18 pt menu bar size
/// down to the small "selected" marker in the sprite rows.
func pokeballIcon(side: CGFloat = 18, state: BallState = .closed) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
        let k = side / 18
        var c = r.insetBy(dx: 1.5 * k, dy: 1.5 * k)
        let ink = NSColor(white: 0.12, alpha: 1)
        let red = NSColor(red: 0.92, green: 0.15, blue: 0.15, alpha: 1)

        if state == .open {
            // The lid swings up about the right edge; the ball sits a little lower so the open lid stays inside the icon.
            c.origin.y -= 1.2 * k
            let mid = NSPoint(x: c.midX, y: c.midY), radius = c.width / 2
            func half(top: Bool) -> NSBezierPath {
                let p = NSBezierPath()
                p.appendArc(withCenter: mid, radius: radius, startAngle: top ? 0 : 180, endAngle: top ? 180 : 360)
                p.close()
                return p
            }
            let base = half(top: false), lid = half(top: true)
            var t = AffineTransform()
            t.translate(x: c.maxX, y: mid.y); t.rotate(byDegrees: -20); t.translate(x: -c.maxX, y: -mid.y)
            lid.transform(using: t)
            NSColor.white.setFill(); base.fill()
            red.setFill(); lid.fill()
            ink.setStroke(); base.lineWidth = 1.3 * k; base.stroke(); lid.lineWidth = 1.3 * k; lid.stroke()
            let b = 4.4 * k
            let button = NSBezierPath(ovalIn: NSRect(x: mid.x - b / 2, y: mid.y - b / 2 - 0.3 * k, width: b, height: b))
            NSColor.white.setFill(); button.fill(); button.lineWidth = 1.2 * k; button.stroke()
            return true
        }

        let circle = NSBezierPath(ovalIn: c)
        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        NSColor.white.setFill(); c.fill()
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
