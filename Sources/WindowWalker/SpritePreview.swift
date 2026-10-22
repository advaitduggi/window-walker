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
    return URL(fileURLWithPath: previewsDir).appendingPathComponent("\(key)-\(size)-\(mtime).png")
}

/// Small static preview of a GIF, cached on disk as a PNG so opening the menu never decodes a GIF
/// after the first time.
func previewImage(for gif: URL) -> CGImage? {
    let png = previewFile(for: gif)
    if let cached = CGImageSourceCreateWithURL(png as CFURL, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) {
        return cached
    }
    guard let src = CGImageSourceCreateWithURL(gif as CFURL, nil), CGImageSourceGetCount(src) > 0 else { return nil }
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                 kCGImageSourceThumbnailMaxPixelSize: 96]
    // A frame a quarter of the way in is usually a better pose than the first.
    let index = CGImageSourceGetCount(src) / 4
    guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary) else { return nil }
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
