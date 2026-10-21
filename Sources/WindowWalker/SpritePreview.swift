import AppKit
import ImageIO

let previewsDir = NSHomeDirectory() + "/.window-walker/previews"

/// Small static preview of a GIF, cached on disk as a PNG so opening the menu never decodes a GIF
/// after the first time. The cache key includes size and modification time, so edited GIFs refresh.
func previewImage(for gif: URL) -> CGImage? {
    let attrs = try? FileManager.default.attributesOfItem(atPath: gif.path)
    let size = (attrs?[.size] as? Int) ?? 0
    let mtime = Int((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    let name = gif.deletingPathExtension().lastPathComponent
    let png = URL(fileURLWithPath: previewsDir).appendingPathComponent("\(name)-\(size)-\(mtime).png")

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

/// Deletes cached previews that no longer belong to any current GIF.
func prunePreviews(keeping gifs: [URL]) {
    let prefixes = gifs.map { $0.deletingPathExtension().lastPathComponent + "-" }
    let cached = (try? FileManager.default.contentsOfDirectory(atPath: previewsDir)) ?? []
    for f in cached where !gifs.isEmpty ? !prefixes.contains(where: { f.hasPrefix($0) }) : true {
        try? FileManager.default.removeItem(atPath: previewsDir + "/" + f)
    }
}
