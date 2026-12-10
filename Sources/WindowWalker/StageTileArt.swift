import AppKit

/// Variation tiles (animation strip, frame timeline, Events pickers) show each picture at its true size relative to Walk, feet on one floor.
/// One formula: the studio draws an animation `shownSize` points high (the size look: the whole picture's height, as the bar loads it), so an
/// animation is `relativeScale = shownSize(k) / shownSize(walk)` times Walk's height. The pictures are pre-rendered at tile size (2x, no smoothing)
/// and the tiles draw them 1:1.
extension StageView {
    /// The height an animation is really drawn at, in points: the one being edited reads the live (staged) size, the others their staged / saved look.
    func shownSize(of k: String) -> CGFloat {
        if k == key { return sizePt }
        return CGFloat((looks[k] ?? baseLook(for: k)).size)
    }
    /// How big an animation looks next to Walk (1 = the same height).
    func relativeScale(of k: String) -> CGFloat {
        let w = max(shownSize(of: "walk"), 1)
        return max(shownSize(of: k), 1) / w
    }

    /// The tile-sized picture: Walk's first picture fits the box, every other picture is `base * rel` high (at most 1.35x Walk so it still reads as
    /// a picture), bottom-centre aligned and clipped to the box.
    func tileImage(_ img: CGImage, key k: String, box: NSSize) -> CGImage? {
        let ref = thumbSrc["walk"] ?? img
        let baseH = min(box.height, box.width * CGFloat(ref.height) / CGFloat(max(ref.width, 1)))
        let h = baseH * min(relativeScale(of: k), 1.35)
        return Self.render(img, height: h, box: box)
    }

    /// Draws `img` `height` points high (aspect kept) at the bottom centre of a 2x canvas of `box` points.
    static func render(_ img: CGImage, height h: CGFloat, box: NSSize) -> CGImage? {
        let W = max(Int(box.width * 2), 1), H = max(Int(box.height * 2), 1)
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        let dh = h * 2, dw = dh * CGFloat(img.width) / CGFloat(max(img.height, 1))
        ctx.draw(img, in: CGRect(x: (CGFloat(W) - dw) / 2, y: 0, width: dw, height: dh))
        return ctx.makeImage()
    }

    /// The animation strip's tile images and notes from the current looks (staged ones included).
    func refreshTiles() {
        guard !editing, !strip.keys.isEmpty else { return }
        let box = strip.tileBox(count: strip.keys.count)
        var images: [String: CGImage] = [:], notes: [String: String] = [:]
        for k in strip.keys {
            guard let src = thumbSrc[k] else { continue }
            if let i = tileImage(src, key: k, box: box) { images[k] = i }
            notes[k] = "Shown at \(Int((relativeScale(of: k) * 100).rounded()))% of Walk"
        }
        strip.setImages(images, notes: notes)
        thumbs = events(from: thumbSrc)
    }

    /// Events pickers use a square box.
    func events(from src: [String: CGImage]) -> [String: CGImage] {
        var out: [String: CGImage] = [:]
        for (k, s) in src { if let i = tileImage(s, key: k, box: NSSize(width: 40, height: 40)) { out[k] = i } }
        return out
    }

    /// One refresh after a burst of changes (a drag), not one per step: a one-shot work item.
    func scheduleTiles() {
        tileWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.editing { self.refreshTimelineImages() } else { self.refreshTiles(); self.rebuildEvents() }
        }
        tileWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    /// The frame editor's timeline: all pictures share ONE scale (this animation's size relative to Walk, at most so the largest picture fits the
    /// tile), bottom-centre aligned, each with its own edit (scale, dx, dy) applied.
    func timelineImages() -> [String: CGImage] {
        guard let sp = edFrames, !edSeq.isEmpty else { return [:] }
        let box = frameStrip.tileBox(count: edSeq.count)
        let pics = edSeq.enumerated().map { (i, q) -> CGImage in FrameEdit.adjusted(sp.frames[q], edAdj.indices.contains(i) ? edAdj[i] : FrameEdit.plain) }
        let ref = thumbSrc["walk"] ?? pics[0]
        let baseH = min(box.height, box.width * CGFloat(ref.height) / CGFloat(max(ref.width, 1)))
        var h = baseH * min(relativeScale(of: key), 1.35)
        let maxW = pics.map { CGFloat($0.width) / CGFloat($0.height) }.max() ?? 1
        h = min(h, box.width / maxW, box.height)   // the largest picture still fits
        var out: [String: CGImage] = [:]
        for (i, p) in pics.enumerated() { if let r = Self.render(p, height: h, box: box) { out["\(i)"] = r } }
        return out
    }
    func refreshTimelineImages() {
        guard editing else { return }
        frameStrip.setImages(timelineImages(), notes: [:])
    }
}
