import AppKit

// MARK: - Overlay window

final class OverlayWindow: NSWindow {
    // Keep the window where we put it, even over the menu bar area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class Walker {
    let window: OverlayWindow
    let spriteLayer = CALayer()
    var sprite: Sprite
    var speed: CGFloat
    var flipped = false   // true if the GIF faces left
    var currentWidth: CGFloat = -1
    var lastFrame = NSRect.null

    /// Timeline of the running walk, so a rebuild (speed/size change, resize) can continue from the sprite's position.
    private struct WalkState {
        var start: CFTimeInterval   // media time at which the animation was at t = 0
        var period: Double
        var dist: CGFloat
    }
    private var walk: WalkState?

    init(sprite: Sprite, speed: CGFloat) {
        self.sprite = sprite
        self.speed = speed
        window = OverlayWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: spriteHeight),
                               styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .statusBar   // above the menu bar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        let view = NSView()
        view.wantsLayer = true
        window.contentView = view

        spriteLayer.bounds = CGRect(origin: .zero, size: sprite.size)
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        spriteLayer.magnificationFilter = .nearest   // keeps pixel art crisp
        spriteLayer.contents = sprite.frames[0]
        view.layer?.addSublayer(spriteLayer)
        startFrameAnimation()
    }

    func startFrameAnimation() {
        guard let a = frameAnimation(for: sprite) else { return }
        spriteLayer.add(a, forKey: "frames")
    }

    /// Back-and-forth walk, flipping at each end. Runs entirely in the render server.
    /// `resume` (real x of the sprite's left edge + heading) continues from where the sprite was.
    func startWalk(width: CGFloat, resume: (x: CGFloat, right: Bool)? = nil) {
        let sw = sprite.size.width
        let dist = max(width - sw, 0)
        let dir: CGFloat = flipped ? -1 : 1
        spriteLayer.removeAnimation(forKey: "walk")
        spriteLayer.removeAnimation(forKey: "flip")
        spriteLayer.position = CGPoint(x: sw / 2, y: sprite.size.height / 2)
        spriteLayer.transform = CATransform3DMakeScale(dir, 1, 1)
        walk = nil
        guard dist > 1 else { return }

        let period = Double(dist / speed) * 2
        var offset = 0.0
        if let resume {
            let frac = Double(min(max(resume.x, 0), dist) / dist)
            offset = resume.right ? frac * period / 2 : period - frac * period / 2
            if offset >= period { offset = 0 }
        }
        walk = WalkState(start: CACurrentMediaTime() - offset, period: period, dist: dist)

        let move = CAKeyframeAnimation(keyPath: "position.x")
        move.values = [sw / 2, sw / 2 + dist, sw / 2]
        move.keyTimes = [0, 0.5, 1]
        move.duration = period
        move.repeatCount = .infinity
        move.timeOffset = offset
        spriteLayer.add(move, forKey: "walk")

        // Quick squash-turn (0.12s) centred on each end of the walk.
        let e = min(0.06 / period, 0.25)
        let flip = CAKeyframeAnimation(keyPath: "transform.scale.x")
        flip.values = [dir, dir, -dir, -dir, dir]
        flip.keyTimes = [0, 0.5 - e, 0.5 + e, 1 - 2 * e, 1].map { NSNumber(value: $0) }
        flip.duration = period
        flip.repeatCount = .infinity
        flip.timeOffset = offset
        spriteLayer.add(flip, forKey: "flip")
    }

    /// Sprite's left-edge x and whether it is heading right, from the running walk timeline.
    func currentPosition() -> (x: CGFloat, right: Bool)? {
        guard let w = walk else { return nil }
        let t = (CACurrentMediaTime() - w.start).truncatingRemainder(dividingBy: w.period)
        let half = w.period / 2
        let right = t < half
        return (CGFloat(right ? t / half : (w.period - t) / half) * w.dist, right)
    }

    func setSprite(_ new: Sprite) {
        sprite = new
        spriteLayer.removeAnimation(forKey: "frames")
        spriteLayer.bounds = CGRect(origin: .zero, size: new.size)
        spriteLayer.contentsScale = CGFloat(new.frames[0].width) / new.size.width
        spriteLayer.contents = new.frames[0]
        startFrameAnimation()
        restartWalk()
    }

    /// Re-adds the frame animation so a new `animationRate` takes effect.
    func restartFrames() {
        spriteLayer.removeAnimation(forKey: "frames")
        startFrameAnimation()
    }

    func setFlipped(_ f: Bool) { flipped = f; restartWalk() }

    func setSpeed(_ v: CGFloat) { speed = v; restartWalk() }

    /// Forces the next `layout` to rebuild the walk animation.
    func restartWalk() { currentWidth = -1; lastFrame = .null }

    func hide() {
        if window.isVisible { window.orderOut(nil) }
        lastFrame = .null
    }

    /// True if another app has a window covering the whole screen, menu bar area included (a fullscreen video
    /// or movie can leave the menu bar reported as visible). Only called from `layout()`, i.e. on notifications.
    /// Normal windows sit at layer 0 and shielding-level players far above; overlays such as Notification
    /// Center (layer 23) and the desktop (negative layers) are ignored, as are maximized windows below the bar.
    private func fullscreenWindowCovers(_ screen: NSScreen) -> Bool {
        let me = Int32(getpid())
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let layer = w[kCGWindowLayer as String] as? Int, layer == 0 || layer > 1_000_000,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict) else { continue }
            if b.minX <= screen.frame.minX + 1, b.minY <= 1, b.width >= screen.frame.width - 1, b.height >= screen.frame.height - 1 { return true }
        }
        return false
    }

    /// Lay the walker along the primary screen's menu bar, or hide it if the bar is hidden.
    func layout() {
        guard let screen = NSScreen.screens.first, screen.frame.maxY - screen.visibleFrame.maxY > 1, !fullscreenWindowCovers(screen) else { hide(); return }
        // Feet on the bar's bottom edge (2pt overlap so they touch it).
        let frame = NSRect(x: screen.frame.minX, y: screen.visibleFrame.maxY - 2 + spriteOffset, width: screen.frame.width, height: spriteHeight)
        guard frame != lastFrame || !window.isVisible else { return }
        lastFrame = frame
        window.setFrame(frame, display: false)
        if abs(frame.width - currentWidth) > 0.5 {
            currentWidth = frame.width
            startWalk(width: frame.width, resume: currentPosition())
        }
        if !window.isVisible { window.orderFrontRegardless() }
    }
}
