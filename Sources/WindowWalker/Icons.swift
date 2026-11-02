import AppKit

/// What the menu bar pokeball shows: closed (sprite is home, or the app is off), open (the sprite is out), or closed with
/// a "z" (the sprite is asleep).
enum BallState { case closed, open, asleep }

/// Pokeball drawn in code (macOS has no pokeball emoji). Scales from the 18 pt menu bar size
/// down to the small "selected" marker in the sprite rows.
func pokeballIcon(side: CGFloat = 18, state: BallState = .closed) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
        let k = side / 18
        let c = r.insetBy(dx: 1.5 * k, dy: 1.5 * k)
        let ink = NSColor(white: 0.12, alpha: 1)
        let red = NSColor(red: 0.92, green: 0.15, blue: 0.15, alpha: 1)

        if state == .open {
            // Full-size ball cracked open: the lid tilts up about the right end of the rim and light shines from the gap.
            let radius = 7.0 * k, mid = NSPoint(x: r.midX - 0.4 * k, y: 7.8 * k), angle: CGFloat = -16
            func half(top: Bool) -> NSBezierPath {
                let p = NSBezierPath()
                p.appendArc(withCenter: mid, radius: radius, startAngle: top ? 0 : 180, endAngle: top ? 180 : 360)
                p.close()
                return p
            }
            let base = half(top: false), lid = half(top: true)
            let hinge = NSPoint(x: mid.x + radius, y: mid.y)
            var t = AffineTransform()
            t.translate(x: hinge.x, y: hinge.y); t.rotate(byDegrees: angle); t.translate(x: -hinge.x, y: -hinge.y)
            lid.transform(using: t)
            let open = NSPoint(x: mid.x - radius, y: mid.y)   // left end of the lid's edge after tilting
            let tilted = t.transform(open)
            let glow = NSBezierPath()
            glow.move(to: hinge); glow.line(to: open); glow.line(to: tilted); glow.close()
            NSColor(red: 1, green: 0.86, blue: 0.25, alpha: 1).setFill(); glow.fill()
            NSColor.white.setFill(); base.fill()
            red.setFill(); lid.fill()
            ink.setStroke()
            for p in [base, lid] { p.lineWidth = 1.3 * k; p.lineJoinStyle = .round; p.stroke() }
            let rim = NSBezierPath(); rim.move(to: open); rim.line(to: hinge)
            rim.lineWidth = 1.3 * k; rim.stroke()
            let b = 4.2 * k
            let button = NSBezierPath(ovalIn: NSRect(x: mid.x - b / 2, y: mid.y - b / 2, width: b, height: b))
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
