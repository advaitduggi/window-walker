import AppKit
import ImageIO

struct Sprite {
    var frames: [CGImage]
    var delays: [Double]
    var size: CGSize   // points
}

func loadSprite(path: String, scale: CGFloat, height: CGFloat = spriteHeight, maxFrames: Int = .max) -> Sprite? {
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
    func delay(_ i: Int) -> Double {
        let gif = (CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let d = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
        return d < 0.02 ? 0.1 : d
    }
    // Long GIFs can be subsampled (previews): keep every `step`th frame and fold the skipped delays into it.
    let step = max(1, Int((Double(count) / Double(maxFrames)).rounded(.up)))
    var frames: [CGImage] = [], delays: [Double] = []
    for i in stride(from: 0, to: count, by: step) {
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, i, opts as CFDictionary) else { continue }
        frames.append(img)
        delays.append((i..<min(i + step, count)).reduce(0) { $0 + delay($1) })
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
    return a
}
