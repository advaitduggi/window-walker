import AppKit

func pokeballIcon() -> NSImage {
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
        let c = r.insetBy(dx: 1.5, dy: 1.5)
        let circle = NSBezierPath(ovalIn: c)
        let ink = NSColor(white: 0.12, alpha: 1)
        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        NSColor.white.setFill(); c.fill()
        NSColor(red: 0.92, green: 0.15, blue: 0.15, alpha: 1).setFill()
        NSRect(x: c.minX, y: c.midY, width: c.width, height: c.height / 2).fill()
        ink.setFill()
        NSRect(x: c.minX, y: c.midY - 0.9, width: c.width, height: 1.8).fill()
        NSGraphicsContext.restoreGraphicsState()
        ink.setStroke(); circle.lineWidth = 1.3; circle.stroke()
        let button = NSBezierPath(ovalIn: NSRect(x: r.midX - 2.6, y: r.midY - 2.6, width: 5.2, height: 5.2))
        NSColor.white.setFill(); button.fill()
        button.lineWidth = 1.3; button.stroke()
        return true
    }
    img.isTemplate = false
    return img
}
