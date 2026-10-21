import AppKit

// MARK: - Overlay window

final class OverlayWindow: NSWindow {
    // Keep the window where we put it, even over the menu bar area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class Walker {
    let window: OverlayWindow
    /// Two clipped views of the same sprite. `left` covers the bar left of the notch (or the whole bar
    /// when there is no notch); `right` covers the bar right of it. Together they make the notch a portal:
    /// the part of the sprite entering one edge appears at the same moment from the other.
    let leftClip = CALayer(), rightClip = CALayer()
    let leftSprite = CALayer(), rightSprite = CALayer()
    var sprite: Sprite
    var speed: CGFloat
    var flipped = false   // true if the GIF faces left
    var currentWidth: CGFloat = -1
    var lastFrame = NSRect.null
    var lastHole: ClosedRange<CGFloat>?
    var currentHole: ClosedRange<CGFloat>?
    var notchPadding: CGFloat = 0   // extra portal width per side (matches Alcove's pill)

    var spriteLayers: [CALayer] { [leftSprite, rightSprite] }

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
        for (clip, layer) in [(leftClip, leftSprite), (rightClip, rightSprite)] {
            clip.masksToBounds = true
            layer.bounds = CGRect(origin: .zero, size: sprite.size)
            layer.contentsGravity = .resizeAspect
            layer.contentsScale = scale
            layer.magnificationFilter = .nearest   // keeps pixel art crisp
            layer.contents = sprite.frames[0]
            clip.addSublayer(layer)
            view.layer?.addSublayer(clip)
        }
        startFrameAnimation()
    }

    func startFrameAnimation() {
        guard sprite.frames.count > 1 else { return }
        let total = sprite.delays.reduce(0, +)
        var t = 0.0
        var keyTimes: [NSNumber] = []
        for d in sprite.delays { keyTimes.append(NSNumber(value: t / total)); t += d }
        for layer in spriteLayers {
            let a = CAKeyframeAnimation(keyPath: "contents")
            a.values = sprite.frames
            a.keyTimes = keyTimes
            a.calculationMode = .discrete
            a.duration = total
            a.repeatCount = .infinity
            layer.add(a, forKey: "frames")
        }
    }

    /// Back-and-forth walk, flipping at each end. Runs entirely in the render server.
    /// `hole` (x-range in window coordinates) is the notch, folded away as a portal.
    func startWalk(width: CGFloat, height: CGFloat, hole: ClosedRange<CGFloat>?) {
        let sw = sprite.size.width
        let hole = hole.flatMap { $0.lowerBound > 0 && $0.upperBound < width ? $0 : nil }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let hole {
            leftClip.frame = CGRect(x: 0, y: 0, width: hole.lowerBound, height: height)
            rightClip.frame = CGRect(x: hole.upperBound, y: 0, width: width - hole.upperBound, height: height)
            rightClip.isHidden = false
        } else {
            leftClip.frame = CGRect(x: 0, y: 0, width: width, height: height)
            rightClip.isHidden = true
        }
        // The walkable strip is the bar with the notch folded away.
        let gap = hole.map { $0.upperBound - $0.lowerBound } ?? 0
        let dist = max(width - gap - sw, 0)
        // Sprite centre in each clip's own coordinates for virtual position u:
        //   left:  u + sw/2        right: u + sw/2 - hole.lower  (= real x + gap - hole.upper)
        let offsets: [CGFloat] = [0, -(hole?.lowerBound ?? 0)]
        let dir: CGFloat = flipped ? -1 : 1
        for (i, layer) in spriteLayers.enumerated() {
            layer.removeAnimation(forKey: "walk")
            layer.removeAnimation(forKey: "flip")
            layer.position = CGPoint(x: sw / 2 + offsets[i], y: height / 2)
            layer.transform = CATransform3DMakeScale(dir, 1, 1)
        }
        CATransaction.commit()
        guard dist > 1 else { return }

        let period = Double(dist / speed) * 2
        // Quick squash-turn (0.12s) centred on each end of the walk.
        let e = min(0.06 / period, 0.25)
        for (i, layer) in spriteLayers.enumerated() {
            let move = CAKeyframeAnimation(keyPath: "position.x")
            move.values = [sw / 2 + offsets[i], sw / 2 + offsets[i] + dist, sw / 2 + offsets[i]]
            move.keyTimes = [0, 0.5, 1]
            move.duration = period
            move.repeatCount = .infinity
            layer.add(move, forKey: "walk")

            let flip = CAKeyframeAnimation(keyPath: "transform.scale.x")
            flip.values = [dir, dir, -dir, -dir, dir]
            flip.keyTimes = [0, 0.5 - e, 0.5 + e, 1 - 2 * e, 1].map { NSNumber(value: $0) }
            flip.duration = period
            flip.repeatCount = .infinity
            layer.add(flip, forKey: "flip")
        }
    }

    func setSprite(_ new: Sprite) {
        sprite = new
        for layer in spriteLayers {
            layer.removeAnimation(forKey: "frames")
            layer.bounds = CGRect(origin: .zero, size: new.size)
            layer.contents = new.frames[0]
        }
        startFrameAnimation()
        restartWalk()
    }

    func setFlipped(_ f: Bool) { flipped = f; restartWalk() }

    func setSpeed(_ v: CGFloat) { speed = v; restartWalk() }

    /// Forces the next `place` to rebuild the walk animation.
    func restartWalk() { currentWidth = -1; lastFrame = .null }

    func setNotchPadding(_ v: CGFloat) { notchPadding = v; restartWalk() }

    func hide() {
        if window.isVisible { window.orderOut(nil) }
        lastFrame = .null
    }

    /// The notch on the primary screen as an x-range in window coordinates (plus padding), if there is one.
    func notchRange(on screen: NSScreen, padding: CGFloat? = nil) -> ClosedRange<CGFloat>? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        let pad = padding ?? notchPadding
        let lo = left.maxX - screen.frame.minX - pad
        let hi = right.minX - screen.frame.minX + pad
        return lo < hi ? lo...hi : nil
    }

    var hasNotch: Bool { NSScreen.screens.first.flatMap { notchRange(on: $0) } != nil }

    /// Lay the walker along the primary screen's menu bar, or hide it if the bar is hidden.
    func layout() {
        guard let screen = NSScreen.screens.first, screen.frame.maxY - screen.visibleFrame.maxY > 1 else { hide(); return }
        // Feet on the bar's bottom edge (2pt overlap so they touch it).
        let frame = NSRect(x: screen.frame.minX, y: screen.visibleFrame.maxY - 2, width: screen.frame.width, height: spriteHeight)
        let hole = notchRange(on: screen)
        guard frame != lastFrame || hole != lastHole || !window.isVisible else { return }
        lastFrame = frame
        lastHole = hole
        window.setFrame(frame, display: false)

        if abs(frame.width - currentWidth) > 0.5 || currentHole != hole {
            currentWidth = frame.width
            currentHole = hole
            startWalk(width: frame.width, height: frame.height, hole: hole)
        }
        if !window.isVisible { window.orderFrontRegardless() }
    }
}
