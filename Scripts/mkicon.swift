// Renders the pokeball app icon into an .iconset directory (arg 1).
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let r = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let ink = NSColor(white: 0.12, alpha: 1)
    let circle = NSBezierPath(ovalIn: r)
    NSGraphicsContext.saveGraphicsState()
    circle.addClip()
    NSColor.white.setFill(); r.fill()
    NSColor(red: 0.92, green: 0.15, blue: 0.15, alpha: 1).setFill()
    NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2).fill()
    ink.setFill()
    NSRect(x: r.minX, y: r.midY - s * 0.025, width: r.width, height: s * 0.05).fill()
    NSGraphicsContext.restoreGraphicsState()
    ink.setStroke(); circle.lineWidth = s * 0.035; circle.stroke()
    let b = NSBezierPath(ovalIn: NSRect(x: s / 2 - s * 0.08, y: s / 2 - s * 0.08, width: s * 0.16, height: s * 0.16))
    NSColor.white.setFill(); b.fill(); b.lineWidth = s * 0.035; b.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = CommandLine.arguments[1]
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}
