#if SELFTEST
import AppKit

/// SELFTEST only: does every animation of the active buddy show at the size it was saved with?
/// For each key: the saved size (`variantMetrics`), the decoded picture's height and, for the animation on the bar, the live layer's height.
/// A mismatch writes `SIZE <key> saved=<pt> decoded=<pt> layer=<pt|-> why=<call site>` to the state log; `Scripts/overhaul-asserts.sh` fails on any.
/// The decoded height may be up to 1.5 pt under the size (ImageIO rounds to whole pixels).
extension AppDelegate {
    /// Runs after the current turn, so a layout that the call site queued has happened.
    func sizeCheckLater(_ why: String) {
        DispatchQueue.main.async { [weak self] in self?.sizeCheck(why) }
    }

    @discardableResult
    func sizeCheck(_ why: String) -> Int {
        guard let path = spritePath, walker.window.isVisible, !walker.asleep, !walker.transitioning else { return 0 }
        var bad = 0, n = 0
        for key in animationKeys(of: path).sorted() {
            let saved = variantMetrics(path, key).size
            let sprite: Sprite?
            if key == "walk" { sprite = walker.baseSprite }
            else if key.hasPrefix("x:") { sprite = walker.extraLoader?(String(key.dropFirst(2))) }
            else if let st = PackState(rawValue: key) { sprite = walker.packLoader?(st) }
            else { sprite = nil }
            guard let sprite else { continue }
            n += 1
            let decoded = sprite.size.height
            let shown = walker.artKey == key
            let layer = shown ? walker.spriteLayer.bounds.height : nil
            var wrong = abs(decoded - saved) > 1.5 && saved * 1.0 <= 1024 / max(sprite.pixelScale, 1)
            if let layer, abs(layer - decoded) > 0.5 { wrong = true }
            if wrong {
                bad += 1
                WWLog.write("SIZE", "\(key) saved=\(String(format: "%.1f", saved)) decoded=\(String(format: "%.1f", decoded)) layer=\(layer.map { String(format: "%.1f", $0) } ?? "-") why=\(why)")
            }
        }
        WWLog.write("sizecheck", "keys=\(n) bad=\(bad) why=\(why)")
        return bad
    }
}
#endif
