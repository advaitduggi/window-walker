import AppKit
import ImageIO

let previewsDir = NSHomeDirectory() + "/.window-walker/previews"

/// Cache file for a GIF's preview. The name holds the GIF's path inside the sprites folder (so the same
/// name in two franchise folders doesn't collide), its size and its modification time (so edits refresh it).
private func previewFile(for gif: URL) -> URL {
    let attrs = try? FileManager.default.attributesOfItem(atPath: gif.path)
    let size = (attrs?[.size] as? Int) ?? 0
    let mtime = Int((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    let root = spritesDir + "/"
    let rel = gif.path.hasPrefix(root) ? String(gif.path.dropFirst(root.count)) : gif.lastPathComponent
    let key = (rel as NSString).deletingPathExtension.replacingOccurrences(of: "/", with: "~")
    return URL(fileURLWithPath: previewsDir).appendingPathComponent("\(key)-\(size)-\(mtime)-t.png")   // -t: trimmed of transparent margins
}

/// The portrait shipped next to a pack's walk picture (`portrait.png`), if there is one: a few hundred bytes, fine to read on the main thread.
/// The buddy's portrait for a feeling (`portraits/<emotion>.png` in a Pokémon pack), nil when the pack has none.
func emotionPortrait(for walk: URL, _ emotion: String) -> CGImage? {
    guard walk.deletingPathExtension().lastPathComponent.lowercased() == "walk" else { return nil }
    let f = Shiny.portrait(walk.deletingLastPathComponent().appendingPathComponent("portraits/\(emotion).png"))
    return CGImageSourceCreateWithURL(f as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

func portraitImage(for walk: URL) -> CGImage? {
    guard walk.deletingPathExtension().lastPathComponent.lowercased() == "walk" else { return nil }
    let portrait = Shiny.portrait(walk.deletingLastPathComponent().appendingPathComponent("portrait.png"))   // the shiny portrait while the buddy is shiny
    return CGImageSourceCreateWithURL(portrait as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

/// Small static preview of a GIF, cached on disk as a PNG so opening the menu never decodes a GIF
/// after the first time.
func previewImage(for gif: URL) -> CGImage? {
    // A pack that ships a portrait (the Pokémon ones do) shows that: one tiny file, nothing to decode or cache.
    if let img = portraitImage(for: gif) { return img }
    let png = previewFile(for: gif)
    if let cached = CGImageSourceCreateWithURL(png as CFURL, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) {
        return cached
    }
    guard let src = CGImageSourceCreateWithURL(gif as CFURL, nil), CGImageSourceGetCount(src) > 0 else { return nil }
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                 kCGImageSourceThumbnailMaxPixelSize: 128]
    // A frame a quarter of the way in is usually a better pose than the first.
    let index = CGImageSourceGetCount(src) / 4
    guard let full = CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary) else { return nil }
    let thumb = trimmedOfMargins(full)   // packs share a canvas with room for every pose: show the buddy, not the room
    try? FileManager.default.createDirectory(atPath: previewsDir, withIntermediateDirectories: true)
    if let dest = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil) {
        CGImageDestinationAddImage(dest, thumb, nil)
        CGImageDestinationFinalize(dest)
    }
    return thumb
}

/// Deletes every cached preview that isn't the current one for a GIF (removed GIFs and outdated versions).
func prunePreviews(keeping gifs: [URL]) {
    let keep = Set(gifs.map { previewFile(for: $0).lastPathComponent })
    let cached = (try? FileManager.default.contentsOfDirectory(atPath: previewsDir)) ?? []
    for f in cached where !keep.contains(f) {
        try? FileManager.default.removeItem(atPath: previewsDir + "/" + f)
    }
}


/// The image cropped to what is drawn (with a pixel of air), so a small buddy on a big canvas still fills its tile.
func trimmedOfMargins(_ img: CGImage) -> CGImage {
    let w = img.width, h = img.height
    guard w > 2, h > 2 else { return img }
    var px = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    var minX = w, minY = h, maxX = -1, maxY = -1
    for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
    guard maxX >= 0 else { return img }
    let box = CGRect(x: max(minX - 1, 0), y: max(minY - 1, 0), width: min(maxX - minX + 3, w - max(minX - 1, 0)), height: min(maxY - minY + 3, h - max(minY - 1, 0)))
    return img.cropping(to: box) ?? img   // the buffer's rows run from the top, like cropping
}
