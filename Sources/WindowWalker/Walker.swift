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

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        spriteLayer.bounds = CGRect(origin: .zero, size: sprite.size)
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.contentsScale = scale
        spriteLayer.magnificationFilter = .nearest   // keeps pixel art crisp
        view.layer?.addSublayer(spriteLayer)
        spriteLayer.contents = sprite.frames[0]
        startFrameAnimation()
    }

    func startFrameAnimation() {
        guard sprite.frames.count > 1 else { return }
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
        spriteLayer.add(a, forKey: "frames")
    }

    /// Back-and-forth walk, flipping at each end. Runs entirely in the render server.
    func startWalk(width: CGFloat) {
        let dist = max(width - sprite.size.width, 0)
        spriteLayer.removeAnimation(forKey: "walk")
        spriteLayer.removeAnimation(forKey: "flip")
        spriteLayer.position = CGPoint(x: sprite.size.width / 2, y: sprite.size.height / 2)
        let dir: CGFloat = flipped ? -1 : 1
        spriteLayer.transform = CATransform3DMakeScale(dir, 1, 1)
        guard dist > 1 else { return }
        let half = Double(dist / speed)
        let period = half * 2

        let move = CAKeyframeAnimation(keyPath: "position.x")
        move.values = [sprite.size.width / 2, sprite.size.width / 2 + dist, sprite.size.width / 2]
        move.keyTimes = [0, 0.5, 1]
        move.duration = period
        move.repeatCount = .infinity
        spriteLayer.add(move, forKey: "walk")

        // Quick squash-turn (0.12s) centred on each end of the walk.
        let e = min(0.06 / period, 0.25)
        let flip = CAKeyframeAnimation(keyPath: "transform.scale.x")
        flip.values = [dir, dir, -dir, -dir, dir]
        flip.keyTimes = [0, 0.5 - e, 0.5 + e, 1 - 2 * e, 1].map { NSNumber(value: $0) }
        flip.duration = period
        flip.repeatCount = .infinity
        spriteLayer.add(flip, forKey: "flip")
    }

    func setSprite(_ new: Sprite) {
        spriteLayer.removeAnimation(forKey: "frames")
        sprite = new
        spriteLayer.bounds = CGRect(origin: .zero, size: new.size)
        spriteLayer.contents = new.frames[0]
        startFrameAnimation()
        restartWalk()
    }

    func setFlipped(_ f: Bool) { flipped = f; restartWalk() }

    func setSpeed(_ v: CGFloat) { speed = v; restartWalk() }

    /// Forces the next `place` to rebuild the walk animation.
    func restartWalk() { currentWidth = -1; lastFrame = .null }

    func hide() {
        if window.isVisible { window.orderOut(nil) }
        lastFrame = .null
    }

    /// Lay the walker along the primary screen's menu bar, or hide it if the bar is hidden.
    func layout() {
        guard let screen = NSScreen.screens.first, screen.frame.maxY - screen.visibleFrame.maxY > 1 else { hide(); return }
        // Feet on the bar's bottom edge (2pt overlap so they touch it).
        let frame = NSRect(x: screen.frame.minX, y: screen.visibleFrame.maxY - 2, width: screen.frame.width, height: spriteHeight)
        guard frame != lastFrame || !window.isVisible else { return }
        lastFrame = frame
        window.setFrame(frame, display: false)
        if abs(frame.width - currentWidth) > 0.5 {
            currentWidth = frame.width
            startWalk(width: frame.width)
        }
        if !window.isVisible { window.orderFrontRegardless() }
    }
}
