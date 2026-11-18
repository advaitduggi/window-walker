import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Sprite sheets: most pixel art online is one picture holding every frame in a grid. This slices one into frames and saves it as an
/// animated PNG in the "Imported" folder of the sprites folder, so it becomes an ordinary buddy.
enum SpriteSheet {
    /// A still picture that is much wider than tall (or the other way round) is very likely a strip of frames.
    static func looksLikeSheet(_ url: URL) -> Bool {
        guard ["png", "webp"].contains(url.pathExtension.lowercased()), let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) == 1,
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 else { return false }
        return w >= 1.8 * h || h >= 1.8 * w
    }

    /// A first guess at the grid: a strip of squares, or a 4x4 grid for a roughly square picture.
    static func guess(width: Int, height: Int) -> (cols: Int, rows: Int) {
        if Double(width) >= 1.8 * Double(height) { return (max(1, Int((Double(width) / Double(height)).rounded())), 1) }
        if Double(height) >= 1.8 * Double(width) { return (1, max(1, Int((Double(height) / Double(width)).rounded()))) }
        return width % 4 == 0 && height % 4 == 0 && width >= 64 ? (4, 4) : (1, 1)
    }

    /// The first `count` cells of the grid, left to right, top to bottom.
    static func slice(_ image: CGImage, cols: Int, rows: Int, count: Int) -> [CGImage] {
        guard cols > 0, rows > 0 else { return [] }
        let w = image.width / cols, h = image.height / rows
        guard w > 0, h > 0 else { return [] }
        var out: [CGImage] = []
        for i in 0..<min(count, cols * rows) {
            if let cell = image.cropping(to: CGRect(x: (i % cols) * w, y: (i / cols) * h, width: w, height: h)) { out.append(cell) }
        }
        return out
    }

    /// Saves frames as an animated PNG (what the app reads as an APNG sprite).
    @discardableResult
    static func write(frames: [CGImage], fps: Double, to url: URL) -> Bool {
        guard !frames.isEmpty, let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, frames.count, nil) else { return false }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        let delay = 1 / min(max(fps, 1), 60)
        for f in frames { CGImageDestinationAddImage(dest, f, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]] as CFDictionary) }
        return CGImageDestinationFinalize(dest)
    }

    static var outputDir: String { spritesDir + "/Imported" }

    static func safeName(_ s: String) -> String {
        let cleaned = s.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Sheet" : cleaned
    }
}

/// The sheet picture with the grid drawn over it, so the cells you are choosing can be seen.
private final class GridPreview: NSView {
    var image: NSImage?
    var cols = 1 { didSet { needsDisplay = true } }
    var rows = 1 { didSet { needsDisplay = true } }
    var frames = 1 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let box = bounds.insetBy(dx: 6, dy: 6)
        let s = min(box.width / image.size.width, box.height / image.size.height)
        let r = NSRect(x: box.midX - image.size.width * s / 2, y: box.midY - image.size.height * s / 2, width: image.size.width * s, height: image.size.height * s)
        image.draw(in: r)
        let cw = r.width / CGFloat(cols), ch = r.height / CGFloat(rows)
        NSColor.systemRed.withAlphaComponent(0.8).setStroke()
        let grid = NSBezierPath()
        for c in 0...cols { grid.move(to: NSPoint(x: r.minX + CGFloat(c) * cw, y: r.minY)); grid.line(to: NSPoint(x: r.minX + CGFloat(c) * cw, y: r.maxY)) }
        for k in 0...rows { grid.move(to: NSPoint(x: r.minX, y: r.minY + CGFloat(k) * ch)); grid.line(to: NSPoint(x: r.maxX, y: r.minY + CGFloat(k) * ch)) }
        grid.lineWidth = 1
        grid.stroke()
        // Cells that will not be used are dimmed.
        NSColor.windowBackgroundColor.withAlphaComponent(0.6).setFill()
        for i in frames..<(cols * rows) {
            NSRect(x: r.minX + CGFloat(i % cols) * cw, y: r.maxY - CGFloat(i / cols + 1) * ch, width: cw, height: ch).fill()
        }
    }
}

extension AppDelegate {
    enum SheetResult { case imported, asIs, cancelled }

    /// "Import Sprite Sheet…" (Buddy page): choose a picture, then the grid.
    func importSheetFromPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let open = NSOpenPanel()
        open.allowedContentTypes = [.png, .webP, .gif]
        open.message = "Choose a sprite sheet: one picture with every frame in a grid"
        open.prompt = "Choose"
        open.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard open.runModal() == .OK, let url = open.url else { return }
        _ = importSheet(url, offerAsIs: false)
    }

    /// Asks how a sheet is laid out (with a live preview), slices it, saves it as an animated PNG in Imported/ and selects it.
    func importSheet(_ url: URL, offerAsIs: Bool) -> SheetResult {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return .cancelled }
        NSApp.activate(ignoringOtherApps: true)
        var (cols, rows) = SpriteSheet.guess(width: image.width, height: image.height)
        var frames = cols * rows
        var fps = 8.0

        let preview = GridPreview(frame: NSRect(x: 0, y: 150, width: 320, height: 110))
        preview.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        let name = NSTextField(string: SpriteSheet.safeName(url.deletingPathExtension().lastPathComponent))
        name.frame = NSRect(x: 90, y: 0, width: 230, height: 22)
        let summary = NSTextField(labelWithString: "")
        summary.font = .systemFont(ofSize: 11); summary.textColor = .secondaryLabelColor
        summary.frame = NSRect(x: 0, y: 28, width: 320, height: 16)

        var steppers: [(label: NSTextField, step: NSStepper)] = []
        func row(_ title: String, y: CGFloat, value: Double, range: ClosedRange<Double>, change: @escaping (Int) -> Void) -> NSStepper {
            let l = NSTextField(labelWithString: title); l.frame = NSRect(x: 0, y: y, width: 90, height: 18)
            let v = NSTextField(labelWithString: ""); v.frame = NSRect(x: 90, y: y, width: 60, height: 18); v.alignment = .right
            let st = NSStepper(); st.minValue = range.lowerBound; st.maxValue = range.upperBound; st.doubleValue = value
            st.frame = NSRect(x: 156, y: y - 2, width: 19, height: 22)
            let handler = StepperHandler { change(Int(st.doubleValue)) }
            st.target = handler; st.action = #selector(StepperHandler.fire)
            objc_setAssociatedObject(st, &stepperHandlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
            steppers.append((v, st))
            return st
        }
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 266))
        func refresh() {
            frames = min(max(frames, 1), cols * rows)
            preview.cols = cols; preview.rows = rows; preview.frames = frames
            steppers[0].label.stringValue = "\(cols)"; steppers[1].label.stringValue = "\(rows)"
            steppers[2].label.stringValue = "\(frames)"; steppers[3].label.stringValue = "\(Int(fps))"
            steppers[2].step.maxValue = Double(cols * rows)
            summary.stringValue = "Each frame is \(image.width / cols) × \(image.height / rows) px"
        }
        let s1 = row("Columns", y: 124, value: Double(cols), range: 1...64) { cols = $0; frames = cols * rows; steppers[2].step.doubleValue = Double(frames); refresh() }
        let s2 = row("Rows", y: 100, value: Double(rows), range: 1...64) { rows = $0; frames = cols * rows; steppers[2].step.doubleValue = Double(frames); refresh() }
        let s3 = row("Frames to use", y: 76, value: Double(frames), range: 1...Double(cols * rows)) { frames = $0; refresh() }
        let s4 = row("Frames per second", y: 52, value: fps, range: 1...30) { fps = Double($0); refresh() }
        _ = (s1, s2, s3, s4)
        let nameLabel = NSTextField(labelWithString: "Name"); nameLabel.frame = NSRect(x: 0, y: 3, width: 90, height: 18)
        for v in [preview, summary, name, nameLabel] + steppers.flatMap({ [$0.label, $0.step] as [NSView] }) { accessory.addSubview(v) }
        refresh()

        let alert = NSAlert()
        alert.messageText = "Import a sprite sheet"
        alert.informativeText = "Set the grid so each cell is one frame. Unused cells are dimmed."
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        if offerAsIs { alert.addButton(withTitle: "Use as one picture") }
        let response = alert.runModal()
        if response == .alertThirdButtonReturn { return .asIs }
        guard response == .alertFirstButtonReturn else { return .cancelled }

        let cells = SpriteSheet.slice(image, cols: cols, rows: rows, count: frames)
        try? FileManager.default.createDirectory(atPath: SpriteSheet.outputDir, withIntermediateDirectories: true)
        let dest = URL(fileURLWithPath: SpriteSheet.outputDir).appendingPathComponent(SpriteSheet.safeName(name.stringValue) + ".png")
        guard SpriteSheet.write(frames: cells, fps: fps, to: dest) else { return .cancelled }
        useSprite(dest.path)
        return .imported
    }
}

private var stepperHandlerKey: UInt8 = 0

/// Lets a stepper call a closure.
private final class StepperHandler: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}
