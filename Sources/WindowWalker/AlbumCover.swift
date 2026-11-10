import AppKit

/// The album cover for the music bubble: Spotify's notification carries a track id but no artwork, so the cover comes from
/// Spotify's public oEmbed endpoint (no login) and is shrunk to a 10x10 pixel picture that fits the bubble's interior.
/// One small request per new track, event-driven (never repeated, never polled); covers are cached by track id.
enum AlbumCover {
    private static var cache: [String: BubbleArt] = [:]
    private static var order: [String] = []
    private static var inFlight: Task<Void, Never>?

    /// Calls `done` on the main queue with the cover bubble, or nil when there is none (local file, offline, no network).
    static func fetch(trackID: String, done: @escaping (BubbleArt?) -> Void) {
        if let hit = cache[trackID] { done(hit); return }
        guard SpotifyNet.validTrackID(trackID),
              let notes = Bubble.noteSingleArt else { done(nil); return }
        inFlight?.cancel()   // a newer track makes the older request pointless
        inFlight = Task.detached(priority: .utility) {
            let pixels = await thumbnail(trackID).flatMap(pixelate)
            guard !Task.isCancelled else { return }
            let art = pixels.map { BubbleArt(frame: notes.frame, glyph: $0) }
            await MainActor.run {
                if let art {
                    cache[trackID] = art
                    order.append(trackID)
                    if order.count > 8 { cache[order.removeFirst()] = nil }
                }
                done(art)
            }
        }
    }

    static func cancel() { inFlight?.cancel(); inFlight = nil }

    private static func thumbnail(_ trackID: String) async -> CGImage? {
        guard let api = SpotifyNet.oembedURL(trackID: trackID),
              let data = await SpotifyNet.fetch(api, .oembed),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = json["thumbnail_url"] as? String, let url = URL(string: s),
              let img = await SpotifyNet.fetch(url, .image),   // refused unless it is on Spotify's own image hosts
              let src = CGImageSourceCreateWithData(img as CFData, nil), CGImageSourceGetCount(src) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0, w <= 4096, h <= 4096 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                            kCGImageSourceThumbnailMaxPixelSize: 160,
                                                            kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }

    /// The cover as a 10x10 picture centred in the bubble's 16x16 glyph image (interior: columns 3-12, rows 2-11).
    private static func pixelate(_ cover: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high   // averages the source down; the bubble then magnifies with nearest-neighbour
        ctx.draw(cover, in: CGRect(x: 3, y: 16 - 12, width: 10, height: 10))   // CG's origin is bottom-left
        return ctx.makeImage()
    }
}
