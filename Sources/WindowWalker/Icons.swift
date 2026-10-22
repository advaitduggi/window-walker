import AppKit

/// Pokeball drawn in code (macOS has no pokeball emoji). Scales from the 18 pt menu bar size
/// down to the small "selected" marker in the sprite rows.
func pokeballIcon(side: CGFloat = 18) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
        let k = side / 18
        let c = r.insetBy(dx: 1.5 * k, dy: 1.5 * k)
        let circle = NSBezierPath(ovalIn: c)
        let ink = NSColor(white: 0.12, alpha: 1)
        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        NSColor.white.setFill(); c.fill()
        NSColor(red: 0.92, green: 0.15, blue: 0.15, alpha: 1).setFill()
        NSRect(x: c.minX, y: c.midY, width: c.width, height: c.height / 2).fill()
        ink.setFill()
        NSRect(x: c.minX, y: c.midY - 0.9 * k, width: c.width, height: 1.8 * k).fill()
        NSGraphicsContext.restoreGraphicsState()
        ink.setStroke(); circle.lineWidth = 1.3 * k; circle.stroke()
        let b = 5.2 * k
        let button = NSBezierPath(ovalIn: NSRect(x: r.midX - b / 2, y: r.midY - b / 2, width: b, height: b))
        NSColor.white.setFill(); button.fill()
        button.lineWidth = 1.3 * k; button.stroke()
        return true
    }
    img.isTemplate = false
    img.accessibilityDescription = "Pokéball"
    return img
}
