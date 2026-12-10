import AppKit
import ImageIO

struct Sprite {
    var frames: [CGImage]
    var delays: [Double]
    var size: CGSize   // points: the picture's own canvas, what every placement (shadow, bubbles, notch, hit box) uses
    /// Set when the frames were drawn on a wider canvas (see `widened`): the pictures are then `layerWidth` points wide and the layer is made that wide.
    var layerWidth: CGFloat? = nil
    /// Pixels per point of the frames (height based, so it holds for wide frames too).
    var pixelScale: CGFloat { guard let f = frames.first, size.height > 0 else { return 1 }; return CGFloat(f.height) / size.height }

    /// The same pictures centred on a canvas `width` points wide (their size and place unchanged), so a shift, a scale-up or a lunge has room to go
    /// where it was moved instead of being cut at the picture's own edge. `size` stays the picture's real size.
    func widened(to width: CGFloat) -> Sprite {
        guard let f0 = frames.first, layerWidth == nil, width > size.width + 0.5 else { return self }
        let px = pixelScale, cw = Int((width * px).rounded()), h = f0.height
        let out: [CGImage] = frames.map { f in
            guard let ctx = CGContext(data: nil, width: cw, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return f }
            ctx.interpolationQuality = .none
            ctx.draw(f, in: CGRect(x: CGFloat(cw - f.width) / 2, y: 0, width: CGFloat(f.width), height: CGFloat(f.height)))
            return ctx.makeImage() ?? f
        }
        var s = self; s.frames = out; s.layerWidth = CGFloat(cw) / px
        return s
    }

    /// The pictures drawn onto another sprite's canvas at their own scale, centred sideways and standing `lift` points higher than that canvas's bottom
    /// (negative = lower). The walk layer shows pictures of other animations at the pauses of a walk (`Walker.idleMixAnimation`), and Core Animation
    /// stretches whatever it is given into the layer's bounds: an animation sized for a bigger canvas (a lunge at 1.6x the walk) came out squeezed small
    /// and standing at the wrong height. Placed this way the creature keeps the size and feet the studio gave it; only what falls outside the walk's canvas is cut.
    func placed(on canvas: CGSize, lift: CGFloat, scale: CGFloat) -> Sprite {
        guard frames.first != nil, size.width > 0, size.height > 0 else { return self }
        if abs(canvas.width - size.width) < 0.5, abs(canvas.height - size.height) < 0.5, abs(lift) < 0.05 { return self }   // already the same canvas
        let px = pixelScale   // pixels per point of this picture
        let cw = max(Int((canvas.width * px).rounded()), 1), ch = max(Int((canvas.height * px).rounded()), 1)
        let out: [CGImage] = frames.map { f in
            guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return f }
            ctx.interpolationQuality = .none
            ctx.draw(f, in: CGRect(x: (CGFloat(cw) - CGFloat(f.width)) / 2, y: lift * px, width: CGFloat(f.width), height: CGFloat(f.height)))
            return ctx.makeImage() ?? f
        }
        return Sprite(frames: out, delays: delays, size: canvas)
    }
}

/// Hard limits on what a sprite file may cost. ImageIO refuses some absurd canvases, but not many-frame files, so the app enforces its own.
enum SpriteLimits {
    static let maxFileBytes = 25 * 1_048_576          // file on disk
    static let maxSourceSide: CGFloat = 8192          // pixels, per frame, in the file
    static let maxDecodedBytes = 48 * 1_048_576       // all decoded frames together; above this frames are dropped evenly (delays merged)
    static let maxFrames = 600                        // frames kept
    static let maxSourceFrames = 5000                 // frames in the file we are willing to even walk through
    static let maxDecodedSide: CGFloat = 1024         // pixels, per decoded frame
}

func loadSprite(path original: String, scale: CGFloat, height: CGFloat = spriteHeight) -> Sprite? {
    let path = Shiny.resolve(original)   // the one place that picks shiny or normal art
    if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int, size > SpriteLimits.maxFileBytes { return nil }
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    let count = CGImageSourceGetCount(src)
    guard count > 0, count <= SpriteLimits.maxSourceFrames,
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let pw = props[kCGImagePropertyPixelWidth] as? CGFloat,
          let ph = props[kCGImagePropertyPixelHeight] as? CGFloat, pw > 0, ph > 0,
          pw <= SpriteLimits.maxSourceSide, ph <= SpriteLimits.maxSourceSide else { return nil }

    let aspect = pw / ph
    let h = min(max(height, CGFloat(sizeRange.lowerBound)), CGFloat(sizeRange.upperBound))   // never trust the caller's size
    let maxPixels = min(max(h * aspect, h) * scale, SpriteLimits.maxDecodedSide)
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
    ]
    // Decoded cost of one frame (ImageIO never upscales), and the stride that keeps the whole sprite inside the budget.
    let shrink = maxPixels / max(pw, ph)   // art smaller than the size asked for is scaled up below, so it costs what the bigger picture costs
    let perFrame = max(1, Int(pw * shrink) * Int(ph * shrink) * 4)
    let stride = max(1, Int((Double(count * perFrame) / Double(SpriteLimits.maxDecodedBytes)).rounded(.up)),
                     Int((Double(count) / Double(SpriteLimits.maxFrames)).rounded(.up)))

    func delay(at i: Int) -> Double {
        // Frame delay: GIF, WebP and APNG (inside the PNG dictionary) each keep it in their own properties dictionary.
        let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
        func get(_ dict: CFString, _ unclamped: CFString, _ clamped: CFString) -> Double? {
            let d = props?[dict] as? [CFString: Any]
            return (d?[unclamped] as? Double) ?? (d?[clamped] as? Double)
        }
        var d = get(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime)
            ?? get(kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime)
            ?? get(kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime)
            ?? 0.1
        if d < 0.02 { d = 0.1 }
        return d
    }
    var frames: [CGImage] = [], delays: [Double] = []
    var i = 0
    while i < count {
        // Keeping every `stride`-th frame; the frames skipped lend their time to the one kept, so the loop keeps its length.
        var d = 0.0
        for j in i..<min(i + stride, count) { d += delay(at: j) }
        if let img = CGImageSourceCreateThumbnailAtIndex(src, i, opts as CFDictionary) { frames.append(upscaled(img, toHeight: (h * scale).rounded(), maxSide: SpriteLimits.maxDecodedSide)); delays.append(d) }
        i += stride
    }
    guard let first = frames.first else { return nil }
    return Sprite(frames: frames, delays: delays,
                  size: CGSize(width: CGFloat(first.width) / scale, height: CGFloat(first.height) / scale))
}

/// ImageIO never enlarges, so pixel art whose own resolution is below the size asked for (a 96 px Pokémon at Size 95) would silently show at its
/// native size. Enlarge it with hard pixels (nearest neighbour) so every picture really is as tall as the size says.
private func upscaled(_ img: CGImage, toHeight target: CGFloat, maxSide: CGFloat) -> CGImage {
    let h = CGFloat(img.height)
    guard target > h * 1.05 else { return img }
    var k = target / h
    k = min(k, maxSide / CGFloat(max(img.width, img.height)))
    guard k > 1.05 else { return img }
    let w2 = Int((CGFloat(img.width) * k).rounded()), h2 = Int((h * k).rounded())
    guard let ctx = CGContext(data: nil, width: w2, height: h2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
    ctx.interpolationQuality = .none
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w2, height: h2))
    return ctx.makeImage() ?? img
}

/// Tiny two-frame placeholder used when no GIF is found.
func fallbackSprite(scale: CGFloat) -> Sprite {
    let side = Int(spriteHeight * scale)
    let frames: [CGImage] = (0..<2).compactMap { i in
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let s = CGFloat(side)
        let bob = i == 0 ? 0 : s * 0.06
        ctx.setFillColor(CGColor(red: 0.95, green: 0.55, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(x: s * 0.2, y: bob, width: s * 0.6, height: s * 0.6))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: s * 0.6, y: s * 0.35 + bob, width: s * 0.08, height: s * 0.1))
        return ctx.makeImage()
    }
    return Sprite(frames: frames, delays: [0.2, 0.2], size: CGSize(width: spriteHeight, height: spriteHeight))
}

/// Infinite frame-swapping animation for a sprite, or nil for a still image.
func frameAnimation(for sprite: Sprite, startFrame: Int = 0) -> CAKeyframeAnimation? {
    guard sprite.frames.count > 1 else { return nil }
    let total = sprite.delays.reduce(0, +)
    var t = 0.0
    var keyTimes: [NSNumber] = []
    for d in sprite.delays { keyTimes.append(NSNumber(value: t / total)); t += d }
    let a = CAKeyframeAnimation(keyPath: "contents")
    a.values = sprite.frames
    a.keyTimes = keyTimes
    a.calculationMode = .discrete
    a.duration = total
    a.repeatCount = .infinity
    a.speed = Float(animationRate)   // runs in the render server, no per-frame work here
    if startFrame > 0, startFrame < sprite.delays.count { a.timeOffset = sprite.delays[..<startFrame].reduce(0, +) }   // carry on from that picture
    return a
}

// MARK: Sprite packs

/// The moods a pack can have art for. `walk` is the one every buddy has.
enum PackState: String, CaseIterable { case walk, idle, work, cheer, sad, pain, sleep, dance }

/// A sprite pack is a folder with a `walk` picture (walk.gif, .png, .apng or .webp) and, optionally, `idle` (Claude is waiting for you),
/// `work` (Claude or a build is working), `cheer` (something succeeded), `sad` (something failed), `sleep` (bedtime: the buddy sleeps
/// upright in that art instead of being turned onto its side) and `dance` (music is playing) pictures. The pack is listed as one buddy
/// named after its folder, and any state without art simply keeps the walk picture (and sleeps the default way, lying on its side).
func packWalk(in dir: URL) -> URL? {
    ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
        .first { isSpriteFile($0) && $0.deletingPathExtension().lastPathComponent.lowercased() == "walk" }
}

/// The art of a pack by mood, given its walk picture (empty for an ordinary sprite).
func packVariants(of walk: String) -> [PackState: String] {
    let url = URL(fileURLWithPath: walk)
    guard url.deletingPathExtension().lastPathComponent.lowercased() == "walk", packWalk(in: url.deletingLastPathComponent())?.lastPathComponent == url.lastPathComponent else { return [:] }   // by name: /var and /private/var are the same folder
    var out: [PackState: String] = [:]
    for f in (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] where isSpriteFile(f) {
        switch f.deletingPathExtension().lastPathComponent.lowercased() {
        case "idle", "stand", "waiting": out[.idle] = f.path
        case "sleep", "sleeping": out[.sleep] = f.path
        case "dance", "music": out[.dance] = f.path
        case "work", "working": out[.work] = f.path
        case "cheer", "happy", "done": out[.cheer] = f.path
        case "sad", "fail", "hurt": out[.sad] = f.path
        case "pain", "ouch": out[.pain] = f.path
        default: break
        }
    }
    return out
}

/// What a buddy is called: its file name, or its folder's name for a pack.
func spriteDisplayName(_ path: String) -> String {
    let url = URL(fileURLWithPath: path)
    let stem = url.deletingPathExtension().lastPathComponent
    if stem.lowercased() == "walk", packWalk(in: url.deletingLastPathComponent())?.lastPathComponent == url.lastPathComponent { return url.deletingLastPathComponent().lastPathComponent }
    return stem
}


/// Decoded variation pictures kept for a moment so switching animations never waits on a disk read and a decode (a few ms to tens of ms on the
/// main thread: a hitch). Small and bounded: least recently used pictures go first. Filled ahead of time off the main thread (`warm`).
final class SpriteCache {
    static let shared = SpriteCache()
    private var items: [String: (sprite: Sprite, bytes: Int, stamp: Int)] = [:]
    private var tick = 0, total = 0
    private let lock = NSLock()
    private let cap = 8 * 1024 * 1024

    /// The key carries the file's modification time and size: a picture that was changed on disk is never served from here.
    private func key(_ path: String, _ scale: CGFloat, _ height: CGFloat) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        let stamp = ((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, (a?[.size] as? NSNumber)?.intValue ?? 0)
        return "\(path)|\(Int(scale))|\(Int((height * 10).rounded()))|\(stamp.0)|\(stamp.1)"
    }

    func sprite(path original: String, scale: CGFloat, height: CGFloat) -> Sprite? {
        let path = Shiny.resolve(original)   // the key carries the shiny state because it is the resolved file
        let k = key(path, scale, height)
        lock.lock()
        if var hit = items[k] { tick += 1; hit.stamp = tick; items[k] = hit; lock.unlock(); return hit.sprite }
        lock.unlock()
        guard let sp = loadSprite(path: path, scale: scale, height: height) else { return nil }
        store(k, sp)
        return sp
    }

    private func store(_ k: String, _ sp: Sprite) {
        let bytes = sp.frames.reduce(0) { $0 + $1.width * $1.height * 4 }
        guard bytes <= cap / 2 else { return }   // one huge picture is not worth keeping
        lock.lock(); defer { lock.unlock() }
        if let old = items[k] { total -= old.bytes }
        tick += 1; items[k] = (sp, bytes, tick); total += bytes
        while total > cap, let oldest = items.min(by: { $0.value.stamp < $1.value.stamp }) { total -= oldest.value.bytes; items[oldest.key] = nil }
    }

    /// Decodes pictures in the background so they are ready when an event asks for them.
    func warm(_ list: [(path: String, scale: CGFloat, height: CGFloat)]) {
        DispatchQueue.global(qos: .utility).async { [self] in
            for it in list { _ = sprite(path: it.path, scale: it.scale, height: it.height) }
        }
    }

    func clear() { lock.lock(); items = [:]; total = 0; lock.unlock() }
}
