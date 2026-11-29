import AppKit
import Carbon.HIToolbox

/// Flappy Buddy: your buddy flaps through gaps in pipes scrolling along the menu bar. Space / ↑ flaps (and starts / retries), Esc quits.
/// Built like the menu bar runner: a dark lane in the bar itself (right of the notch on a notched Mac), a key window that takes
/// the keyboard while the game is open and hands it back, one 60 Hz timer only while a run is in progress, everything freed on end().
/// The ceiling is forgiving (you can fly off the top of the screen); the floor is not.
final class FlappyGame {
    static private(set) var current: FlappyGame?
    static let bestKey = "flappyBest"
    static func stop() { current?.end() }

    private enum Phase { case ready, running, over }
    private struct Pipe { let layer: CALayer; var x: CGFloat; let gapBottom: CGFloat; let gapTop: CGFloat; var scored: Bool }

    // Everything scales with the bar's height, like the runner (k = 1 would be a 72 pt bar).
    private let k: CGFloat
    private let fieldH: CGFloat, fieldW: CGFloat, fieldX: CGFloat
    private let floorY: CGFloat, playerH: CGFloat, playerW: CGFloat, playerX: CGFloat
    private let pipeW: CGFloat, gapH: CGFloat
    private let gravity: CGFloat, flapSpeed: CGFloat
    private let startSpeed: CGFloat, maxSpeed: CGFloat, accel: CGFloat

    private let walker: Walker
    private let window: GameWindow
    private var previousApp: NSRunningApplication?
    private let root = CALayer()
    private let back = CALayer()
    private let player = CALayer()
    private lazy var art = GameArt(walker: walker)
    private let scoreText = CATextLayer()
    private let message = CATextLayer()
    private var pipes: [Pipe] = []

    private var phase = Phase.ready
    private var timer: Timer?
    private var idleTimer: DispatchSourceTimer?
    private var last = CACurrentMediaTime()
    private var y: CGFloat = 0, vy: CGFloat = 0, speed: CGFloat = 0, dist: CGFloat = 0, untilNext: CGFloat = 0
    private var lastCenter: CGFloat = 0
    private var score = 0, best: Int
    private var closing = false
    var onCrash: (() -> Void)?
    var onEnd: (() -> Void)?

    // MARK: Start / end

    static func start(walker: Walker, onCrash: (() -> Void)? = nil, onEnd: (() -> Void)? = nil) -> FlappyGame? {
        guard current == nil, let screen = NSScreen.screens.first else { return nil }
        let g = FlappyGame(walker: walker, screen: screen)
        g.onCrash = onCrash; g.onEnd = onEnd
        current = g
        g.open(screen)
        return g
    }

    private init(walker: Walker, screen: NSScreen) {
        self.walker = walker
        let bar = max(screen.frame.maxY - screen.visibleFrame.maxY, 22)
        fieldH = bar + 1
        k = bar / 72
        floorY = 2
        playerH = bar * 0.36
        gapH = bar * 0.66
        pipeW = max(10, 20 * k.squareRoot())
        gravity = 600 * k; flapSpeed = 139 * k          // slow fall; a flap lifts about a fifth of the bar (16 of 72) in about a quarter second
        let ks = k.squareRoot()
        startSpeed = 150 * ks; maxSpeed = 260 * ks; accel = 2.5 * ks
        if let span = MiniGame.fieldSpan(screen: screen, walker: walker) {
            fieldX = span.x
            fieldW = span.w
        } else {
            fieldW = min(640, screen.frame.width - 40)
            fieldX = screen.frame.midX - fieldW / 2
        }
        playerX = 48
        let aspect = walker.sprite.size.height > 0 ? walker.sprite.size.width / walker.sprite.size.height : 1
        playerW = min(max(playerH * aspect, 10), 48)
        best = min(max(UserDefaults.standard.integer(forKey: FlappyGame.bestKey), 0), 99_999)
        window = GameWindow(contentRect: NSRect(x: 0, y: 0, width: fieldW, height: fieldH), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.onKey = { [weak self] id in self?.key(id) }
        let view = NSView()
        view.wantsLayer = true
        window.contentView = view
    }

    private func open(_ screen: NSScreen) {
        let scale = screen.backingScaleFactor
        window.setFrame(NSRect(x: fieldX, y: screen.visibleFrame.maxY - 1, width: fieldW, height: fieldH), display: false)
        walker.gameHolding = true
        walker.layout()   // hides the walking buddy

        guard let host = window.contentView?.layer else { return }
        root.frame = CGRect(x: 0, y: 0, width: fieldW, height: fieldH)
        host.addSublayer(root)

        back.frame = root.bounds
        back.backgroundColor = CGColor(gray: 0.05, alpha: 0.55)
        back.cornerRadius = 6
        root.addSublayer(back)

        let line = CALayer()
        line.frame = CGRect(x: 8, y: floorY - 1, width: fieldW - 16, height: 1)
        line.backgroundColor = CGColor(gray: 1, alpha: 0.55)
        root.addSublayer(line)

        player.bounds = CGRect(x: 0, y: 0, width: playerW, height: playerH)
        player.contentsGravity = .resizeAspect
        player.contentsScale = scale
        player.magnificationFilter = .nearest
        player.contents = walker.sprite.frames.first
        if let a = frameAnimation(for: walker.sprite) { player.add(a, forKey: "frames") }
        root.addSublayer(player)
        art.show([.idle], on: player)

        for t in [scoreText, message] {
            t.font = NSFont.monospacedSystemFont(ofSize: 9, weight: .bold)
            t.fontSize = 9
            t.foregroundColor = CGColor(gray: 1, alpha: 0.9)
            t.contentsScale = scale
            root.addSublayer(t)
        }
        scoreText.alignmentMode = .right
        scoreText.frame = CGRect(x: 0, y: fieldH - 13, width: fieldW - 8, height: 12)
        message.alignmentMode = .left
        message.frame = CGRect(x: 8, y: fieldH - 13, width: fieldW - 190, height: 12)
        reset()
        message.string = "Space to flap  ·  Esc to quit"

        armIdleClose()   // a forgotten game closes itself
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let grow = CABasicAnimation(keyPath: "opacity")
            grow.fromValue = 0; grow.toValue = 1
            grow.duration = 0.25
            root.add(grow, forKey: "fade")
        }
    }

    func end() {
        guard !closing else { return }
        closing = true
        timer?.invalidate(); timer = nil
        idleTimer?.cancel(); idleTimer = nil
        FlappyGame.current = nil
        walker.gameHolding = false
        let finish = { [window, walker, onEnd, previousApp] in
            window.orderOut(nil)
            if NSApp.isActive { previousApp?.activate() }   // give the keyboard back to the app you were in
            walker.layout()
            onEnd?()
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { finish(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock(finish)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0
        fade.duration = 0.2
        fade.fillMode = .forwards; fade.isRemovedOnCompletion = false
        root.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private func armIdleClose() {
        idleTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 12)
        t.setEventHandler { [weak self] in self?.end() }
        t.resume()
        idleTimer = t
    }

    // MARK: Play

    private func reset() {
        for p in pipes { p.layer.removeFromSuperlayer() }
        pipes = []
        speed = startSpeed; dist = 0; score = 0; vy = 0
        y = (fieldH - playerH) / 2
        lastCenter = fieldH / 2
        untilNext = 0
        player.removeAnimation(forKey: "crash")
        art.show([.walk], on: player)
        back.removeAnimation(forKey: "flash")
        place()
        updateScore()
    }

    /// Space / ↑: start, flap or retry. Esc quits.
    fileprivate func key(_ id: Int) {
        guard !closing else { return }
        if id == 3 { end(); return }
        switch phase {
        case .ready:
            idleTimer?.cancel(); idleTimer = nil
            phase = .running
            message.string = ""
            begin()
            flap()
        case .running: flap()
        case .over:
            idleTimer?.cancel(); idleTimer = nil
            reset()
            phase = .running
            message.string = ""
            begin()
            flap()
        }
    }

    private func flap() { vy = flapSpeed; art.show([.cheer], on: player) }   // the hop picture while it rises

    private func begin() {
        last = CACurrentMediaTime()
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(now - last, 0.05))
        last = now
        speed = min(speed + accel * dt, maxSpeed)
        dist += speed * dt
        vy -= gravity * dt
        if vy < 0 { art.show([.walk], on: player) }
        y += vy * dt
        if y + playerH > fieldH { y = fieldH - playerH; if vy > 0 { vy = 0 } }   // the ceiling just stops you
        untilNext -= speed * dt
        if untilNext <= 0 { spawn() }
        for i in pipes.indices {
            pipes[i].x -= speed * dt
            if !pipes[i].scored && pipes[i].x + pipeW < playerX { pipes[i].scored = true; score += 1 }
        }
        if let first = pipes.first, first.x + pipeW + 6 < 0 { first.layer.removeFromSuperlayer(); pipes.removeFirst() }
        place()
        if y <= floorY || collided() { crash() }
    }

    private func spawn() {
        // The next gap is never more than ~a third of the bar away from the last one, so it is always reachable.
        let lo = floorY + gapH / 2 + 3, hi = fieldH - gapH / 2 - 3
        let step = fieldH * 0.34
        let center = min(max(CGFloat.random(in: (lastCenter - step)...(lastCenter + step)), lo), hi)
        lastCenter = center
        let gapBottom = center - gapH / 2, gapTop = center + gapH / 2

        let holder = CALayer()
        holder.bounds = CGRect(x: 0, y: 0, width: pipeW, height: fieldH)
        holder.anchorPoint = .zero
        let body = CGColor(red: 0.30, green: 0.72, blue: 0.32, alpha: 1)
        let edge = CGColor(red: 0.10, green: 0.36, blue: 0.14, alpha: 1)
        let capColor = CGColor(red: 0.42, green: 0.84, blue: 0.40, alpha: 1)
        func block(_ r: CGRect, _ c: CGColor) {
            let l = CALayer()
            l.frame = r
            l.backgroundColor = c
            l.borderColor = edge
            l.borderWidth = 1
            holder.addSublayer(l)
        }
        let capH = max(3, 6 * k), over: CGFloat = 2
        block(CGRect(x: 0, y: -2, width: pipeW, height: gapBottom + 2), body)                       // bottom pipe
        block(CGRect(x: 0, y: gapTop, width: pipeW, height: fieldH - gapTop + 2), body)             // top pipe
        block(CGRect(x: -over, y: gapBottom - capH, width: pipeW + over * 2, height: capH), capColor)   // caps
        block(CGRect(x: -over, y: gapTop, width: pipeW + over * 2, height: capH), capColor)
        root.addSublayer(holder)
        pipes.append(Pipe(layer: holder, x: fieldW + 4, gapBottom: gapBottom, gapTop: gapTop, scored: false))
        untilNext = speed * 1.55 + pipeW   // distance to the next pipe
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        player.position = CGPoint(x: playerX + playerW / 2, y: y + playerH / 2)
        let tilt = max(-0.7, min(0.45, vy / (flapSpeed * 1.6)))   // nose up when rising, down when falling
        var t = walker.flipped ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity   // the GIF faces left: fly right anyway
        t = CATransform3DRotate(t, tilt * (walker.flipped ? -1 : 1), 0, 0, 1)
        player.transform = t
        for p in pipes { p.layer.position = CGPoint(x: p.x, y: 0) }
        updateScore()
        CATransaction.commit()
    }

    private func updateScore() { scoreText.string = String(format: "HI %03d   %03d", max(best, score), score) }

    private func collided() -> Bool {
        let p = CGRect(x: playerX + playerW * 0.2, y: y + playerH * 0.12, width: playerW * 0.6, height: playerH * 0.76)
        for pipe in pipes {
            let x = pipe.x - 2, w = pipeW + 4
            if p.maxX < x || p.minX > x + w { continue }
            if p.minY < pipe.gapBottom || p.maxY > pipe.gapTop { return true }
        }
        return false
    }

    private func crash() {
        phase = .over
        timer?.invalidate(); timer = nil
        art.show([.pain, .sad], on: player)   // hurt
        let isBest = score > best
        if isBest { best = min(score, 99_999); UserDefaults.standard.set(best, forKey: FlappyGame.bestKey) }
        updateScore()
        message.string = (isBest ? "NEW BEST!  " : "GAME OVER  ") + "Space to retry"
        onCrash?()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let flash = CAKeyframeAnimation(keyPath: "backgroundColor")
            flash.values = [back.backgroundColor!, CGColor(red: 0.6, green: 0.08, blue: 0.08, alpha: 0.7), back.backgroundColor!]
            flash.duration = 0.4
            back.add(flash, forKey: "flash")
        }
        armIdleClose()
    }

    #if SELFTEST
    var selfTestInfo: String { "flappy=\(phase) score=\(score) pipes=\(pipes.count) best=\(best) timer=\(timer != nil)" }
    func selfTestKey(_ id: Int) { key(id) }
    #endif
}
