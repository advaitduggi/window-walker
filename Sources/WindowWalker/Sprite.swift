import AppKit
import ImageIO

struct Sprite {
    var frames: [CGImage]
    var delays: [Double]
    var size: CGSize   // points
}

func loadSprite(path: String, scale: CGFloat, height: CGFloat = spriteHeight) -> Sprite? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    let count = CGImageSourceGetCount(src)
    guard count > 0,
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let pw = props[kCGImagePropertyPixelWidth] as? CGFloat,
          let ph = props[kCGImagePropertyPixelHeight] as? CGFloat, pw > 0, ph > 0 else { return nil }

    let aspect = pw / ph
    let maxPixels = max(height * aspect, height) * scale
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
    ]
    var frames: [CGImage] = [], delays: [Double] = []
    for i in 0..<count {
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, i, opts as CFDictionary) else { continue }
        frames.append(img)
        // Frame delay: GIF, WebP and APNG (inside the PNG dictionary) each keep it in their own properties dictionary.
        let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
        func delay(_ dict: CFString, _ unclamped: CFString, _ clamped: CFString) -> Double? {
            let d = props?[dict] as? [CFString: Any]
            return (d?[unclamped] as? Double) ?? (d?[clamped] as? Double)
        }
        var d = delay(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime)
            ?? delay(kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime)
            ?? delay(kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime)
            ?? 0.1
        if d < 0.02 { d = 0.1 }
        delays.append(d)
    }
    guard let first = frames.first else { return nil }
    return Sprite(frames: frames, delays: delays,
                  size: CGSize(width: CGFloat(first.width) / scale, height: CGFloat(first.height) / scale))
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
func frameAnimation(for sprite: Sprite) -> CAKeyframeAnimation? {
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
    return a
}

// MARK: Sprite packs

/// The moods a pack can have art for. `walk` is the one every buddy has.
enum PackState: String, CaseIterable { case walk, work, cheer, sad }

/// A sprite pack is a folder with a `walk` picture (walk.gif, .png, .apng or .webp) and, optionally, `work`, `cheer` and `sad` pictures
/// for when Claude or a build is working, when something succeeds, and when something fails. The pack is listed as one buddy
/// named after its folder, and any state without art simply keeps the walk picture.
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
        case "work", "working": out[.work] = f.path
        case "cheer", "happy", "done": out[.cheer] = f.path
        case "sad", "fail": out[.sad] = f.path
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
