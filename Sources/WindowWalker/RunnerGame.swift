import AppKit
import Carbon.HIToolbox

/// Menu bar runner: your buddy runs on a ground line and you jump the cacti with ⌥Space.
/// The field is a dark lane inside the menu bar itself (right of the notch on a notched Mac), the buddy stands on the bar's lower edge as usual. It only exists while you play (built on start, freed on end), so idle cost stays zero. A game is the one place with a per-frame
/// timer (60 Hz, only while a run is in progress; it stops on game over); everything else in the app stays event-driven.
/// Input: the game window takes keyboard focus while open (Space / ↑ jump and start / retry, Esc quits) and hands it back to your previous app; Carbon hotkeys are kept as a fallback.
/// The window stays click-through like the buddy's, so nothing else on the Mac is blocked.
/// The game's window takes keyboard focus while it is open, so Space / ↑ / Esc reach it whatever app you were in
/// (macOS no longer delivers option-only Carbon hotkeys, and global key monitors need extra permissions).
final class GameWindow: OverlayWindow {
    var onKey: ((Int) -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Space, kVK_UpArrow: onKey?(1)
        case kVK_Escape: onKey?(3)
        default: break
        }
    }
}

final class RunnerGame {
    static private(set) var current: RunnerGame?
    static let bestKey = "gameBest"

    private enum Phase { case ready, running, over }

    // Tuning (points, seconds)
    // The field is the menu bar itself, so everything scales with the bar's height (k = 1 would be a 72 pt tall bar):
    // heights and gravity scale with k so a jump takes the same half second, speeds with its square root.
    private let k: CGFloat
    private let fieldH: CGFloat, groundY: CGFloat, playerH: CGFloat, playerX: CGFloat
    private let jumpSpeed: CGFloat, gravity: CGFloat                    // apex ~ 0.47 * bar height, 0.5 s in the air
    private let startSpeed: CGFloat, maxSpeed: CGFloat, accel: CGFloat
    private let fieldX: CGFloat

    private struct Obstacle { var layer: CALayer; var x: CGFloat; var w: CGFloat; var h: CGFloat }

    private let walker: Walker
    private let window: GameWindow
    private var previousApp: NSRunningApplication?
    private let root = CALayer()
    private let player = CALayer()
    private lazy var art = GameArt(walker: walker)
    private let scoreText = CATextLayer()
    private let message = CATextLayer()
    private let back = CALayer()
    private var dashes: [CALayer] = []
    private var obstacles: [Obstacle] = []
    private let fieldW: CGFloat
    private let playerW: CGFloat

    private var phase = Phase.ready
    private var timer: Timer?
    private var idleTimer: DispatchSourceTimer?
    private var last = CACurrentMediaTime()
    private var speed: CGFloat = 0, dist: CGFloat = 0, y: CGFloat = 0, vy: CGFloat = 0, untilNext: CGFloat = 0
    private var best: Int
    private var closing = false
    private var jumps = 0
    var onCrash: (() -> Void)?
    var onEnd: (() -> Void)?

    // MARK: Start / end

    /// Opens the field under the menu bar and hides the walking buddy. Returns nil if there is no screen to put it on.
    static func start(walker: Walker, onCrash: (() -> Void)? = nil, onEnd: (() -> Void)? = nil) -> RunnerGame? {
        guard current == nil, let screen = NSScreen.screens.first else { return nil }
        let g = RunnerGame(walker: walker, screen: screen)
        g.onCrash = onCrash; g.onEnd = onEnd
        current = g
        g.open(screen)
        return g
    }

    static func stop() { current?.end() }

    private init(walker: Walker, screen: NSScreen) {
        self.walker = walker
        // Menu bar height; the field covers the free stretch right of the notch, or the middle of a bar without one.
        let bar = max(screen.frame.maxY - screen.visibleFrame.maxY, 22)
        fieldH = bar + 1
        k = bar / 72
        groundY = 2; playerH = bar * 0.5; playerX = 40
        jumpSpeed = 270 * k; gravity = 1070 * k
        let ks = k.squareRoot()
        startSpeed = 240 * ks; maxSpeed = 560 * ks; accel = 8 * ks
        if let span = MiniGame.fieldSpan(screen: screen, walker: walker) {
            fieldX = span.x
            fieldW = span.w
        } else {
            fieldW = min(640, screen.frame.width - 40)
            fieldX = screen.frame.midX - fieldW / 2
        }
        let aspect = walker.sprite.size.height > 0 ? walker.sprite.size.width / walker.sprite.size.height : 1
        playerW = min(max(playerH * aspect, 12), 64)
        let n = UserDefaults.standard.integer(forKey: RunnerGame.bestKey)
        best = min(max(n, 0), 99_999)
        window = GameWindow(contentRect: NSRect(x: 0, y: 0, width: fieldW, height: fieldH), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.onKey = { [weak self] id in self?.key(id) }
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        window.contentView = view
    }

    private func open(_ screen: NSScreen) {
        let scale = screen.backingScaleFactor
        window.setFrame(NSRect(x: fieldX, y: screen.visibleFrame.maxY - 1, width: fieldW, height: fieldH), display: false)   // feet on the bar's lower edge, like the walking buddy
        walker.gameHolding = true
        walker.layout()   // hides the walking buddy

        guard let host = window.contentView?.layer else { return }
        root.frame = CGRect(x: 0, y: 0, width: fieldW, height: fieldH)
        host.addSublayer(root)

        back.frame = root.bounds
        back.backgroundColor = CGColor(gray: 0.05, alpha: 0.55)   // a dark lane in the bar, so the art reads on any menu bar colour
        back.cornerRadius = 6
        root.addSublayer(back)

        let line = CALayer()
        line.frame = CGRect(x: 8, y: groundY - 1, width: fieldW - 16, height: 1)
        line.backgroundColor = CGColor(gray: 1, alpha: 0.55)
        root.addSublayer(line)
        var x: CGFloat = 20
        while x < fieldW - 20 {   // ground specks that scroll with the speed
            let d = CALayer()
            d.bounds = CGRect(x: 0, y: 0, width: CGFloat.random(in: 2...5), height: 1)
            d.anchorPoint = .zero
            d.position = CGPoint(x: x, y: groundY - CGFloat.random(in: 3...5))
            d.backgroundColor = CGColor(gray: 1, alpha: 0.28)
            root.addSublayer(d); dashes.append(d)
            x += CGFloat.random(in: 24...60)
        }

        player.bounds = CGRect(x: 0, y: 0, width: playerW, height: playerH)
        player.contentsGravity = .resizeAspect
        player.contentsScale = scale
        player.magnificationFilter = .nearest
        player.contents = walker.sprite.frames.first
        if walker.flipped { player.transform = CATransform3DMakeScale(-1, 1, 1) }   // the GIF faces left: run right anyway
        if let a = frameAnimation(for: walker.sprite) { player.add(a, forKey: "frames") }
        root.addSublayer(player)
        art.show([.idle], on: player)   // waiting for the first press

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
        message.frame = CGRect(x: 8, y: fieldH - 13, width: fieldW - 190, height: 12)   // top left, away from the runner and the score
        reset()
        message.string = "Space to jump (again in the air to double jump)  ·  Esc to quit"

        RunnerGame.registerKeys()
        armIdleClose()   // Space is taken system-wide while the game is open, so a forgotten game closes itself
        // Take keyboard focus (remembering where it was) so Space reaches the game from any app.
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
        RunnerGame.unregisterKeys()
        RunnerGame.current = nil
        walker.gameHolding = false
        let finish = { [window, walker, onEnd, previousApp] in
            window.orderOut(nil)
            if NSApp.isActive { previousApp?.activate() }   // give the keyboard back to the app you were in
            walker.layout()   // the buddy walks on from where it was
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

    // MARK: Play

    private func reset() {
        for o in obstacles { o.layer.removeFromSuperlayer() }
        obstacles = []
        speed = startSpeed; dist = 0; y = 0; vy = 0; jumps = 0; untilNext = 260 * k.squareRoot()
        player.removeAnimation(forKey: "crash")
        back.removeAnimation(forKey: "flash")
        art.show([.walk], on: player)
        place()
        updateScore()
    }

    /// Space / ↑ (or ⌥Space / ⌥↑): start, jump or retry.
    fileprivate func key(_ id: Int) {
        guard !closing else { return }
        if id == 3 { end(); return }
        switch phase {
        case .ready:
            idleTimer?.cancel(); idleTimer = nil
            phase = .running
            message.string = ""
            begin()
            jump()
        case .running: jump()
        case .over:
            idleTimer?.cancel(); idleTimer = nil
            reset()
            phase = .running
            message.string = ""
            begin()
            jump()
        }
    }

    /// First press jumps; a second press in the air jumps again (a double jump), which clears the tall cacti and the tight pairs.
    /// Going above the top of the bar is fine: the lane simply runs off the top of the screen.
    private func jump() {
        if y == 0 { vy = jumpSpeed; jumps = 1; art.show([.cheer], on: player) }   // the hop picture, if it has one
        else if jumps < 2 { vy = jumpSpeed; jumps = 2; art.show([.work, .cheer], on: player) }   // the charge for the double jump
    }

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
        if y > 0 || vy > 0 {
            vy -= gravity * dt
            y += vy * dt
            if y <= 0 { y = 0; vy = 0; jumps = 0; art.show([.walk], on: player) }
        }
        untilNext -= speed * dt
        if untilNext <= 0 { spawn() }
        for i in obstacles.indices { obstacles[i].x -= speed * dt }
        if let first = obstacles.first, first.x + first.w < -4 { first.layer.removeFromSuperlayer(); obstacles.removeFirst() }
        place()
        if collided() { crash() }
    }

    private func spawn() {
        enum Kind { case small, tall, rock }
        // A pattern is a row of obstacles; `tight` ones are separated by a gap too small to land in, so they need a double jump.
        let early = dist < 1200   // the first ~120 points: singles only, to warm up
        var parts: [Kind]
        var tight = false
        switch early ? Int.random(in: 0..<5) : Int.random(in: 0..<14) {
        case 0, 1: parts = [.small]
        case 2: parts = [.rock]
        case 3: parts = [.small, .small]           // two cacti side by side (one wide obstacle)
        case 4: parts = [.tall]                    // needs a double jump
        case 5, 6: parts = [.small, .small]; tight = true
        case 7, 8: parts = [.rock, .tall]; tight = true
        case 9: parts = [.tall, .small]; tight = true
        case 10: parts = [.small, .rock, .small]; tight = true   // a run of three
        case 11: parts = [.small, .small, .small]; tight = true
        case 12: parts = [.tall, .tall]; tight = true
        default: parts = [.rock]
        }
        let px: CGFloat = max(1, (2 * k).rounded(.up))   // one grid pixel; whole points keep the art crisp
        var x = fieldW + 4
        var span: CGFloat = 0
        var made: [(CALayer, CGFloat, CGFloat, CGFloat)] = []
        for (i, kind) in parts.enumerated() {
            var rows: [String]
            switch kind { case .small: rows = RunnerArt.smallCactus; case .tall: rows = RunnerArt.tallCactus; case .rock: rows = RunnerArt.rock }
            if !tight && parts.count == 2 && i == 1 { continue }   // the plain double is one wide obstacle, built below
            if !tight && parts == [.small, .small] { rows = rows.map { $0 + "." + $0 } }
            guard let img = RunnerArt.image(rows) else { continue }
            let w = CGFloat(rows.map(\.count).max() ?? 1) * px, h = CGFloat(rows.count) * px
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: w, height: h)
            l.anchorPoint = .zero
            l.contents = img
            l.magnificationFilter = .nearest
            l.contentsScale = window.screen?.backingScaleFactor ?? 2
            root.addSublayer(l)
            made.append((l, x, w, h))
            if i < parts.count - 1 && tight {
                let gap = max(speed * CGFloat.random(in: 0.18...0.26), 14 * k)   // too short to land between, short enough for one double jump
                x += w + gap; span += w + gap
            } else { span += w }
        }
        for m in made { obstacles.append(Obstacle(layer: m.0, x: m.1, w: m.2, h: m.3)) }
        // Distance until the next pattern starts: past this one, plus room to land and set up the next jump.
        untilNext = span + speed * CGFloat.random(in: (tight ? 0.9...1.4 : 0.7...1.3)) + 60 * k
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        player.position = CGPoint(x: playerX + playerW / 2, y: groundY + y + playerH / 2)
        for o in obstacles { o.layer.position = CGPoint(x: o.x, y: groundY) }
        for d in dashes {
            // Specks live in the base layout; scroll them with the ground and wrap.
            var p = d.position
            p.x -= speedStep
            if p.x < 6 { p.x += fieldW - 12 }
            d.position = p
        }
        updateScore()
        CATransaction.commit()
    }

    private var speedStep: CGFloat { phase == .running ? speed / 60 : 0 }

    private func updateScore() {
        let s = Int(dist / 10)
        scoreText.string = String(format: "HI %05d   %05d", max(best, s), s)
    }

    private func collided() -> Bool {
        let p = CGRect(x: playerX + playerW * 0.22, y: groundY + y + playerH * 0.05, width: playerW * 0.56, height: playerH * 0.75)
        for o in obstacles {
            let r = CGRect(x: o.x + 2, y: groundY, width: o.w - 4, height: o.h - 3)
            if p.intersects(r) { return true }
        }
        return false
    }

    private func crash() {
        phase = .over
        timer?.invalidate(); timer = nil
        let score = Int(dist / 10)
        let isBest = score > best
        if isBest { best = min(score, 99_999); UserDefaults.standard.set(best, forKey: RunnerGame.bestKey) }
        updateScore()
        message.string = (isBest ? "NEW BEST!  " : "GAME OVER  ") + "Space to retry"
        onCrash?()
        art.show([.pain, .sad], on: player)   // hurt
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let shake = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            shake.values = [0, 0.35, -0.3, 0.2, 0]; shake.duration = 0.35; shake.isAdditive = true
            player.add(shake, forKey: "crash")
            let flash = CAKeyframeAnimation(keyPath: "backgroundColor")
            flash.values = [back.backgroundColor!, CGColor(red: 0.6, green: 0.08, blue: 0.08, alpha: 0.7), back.backgroundColor!]
            flash.duration = 0.4
            back.add(flash, forKey: "flash")
        }
        armIdleClose()   // Nobody retries: close by itself (one-shot).
    }

    private func armIdleClose() {
        idleTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 12)
        t.setEventHandler { [weak self] in self?.end() }
        t.resume()
        idleTimer = t
    }

    // MARK: Hotkeys (only registered while the game is open)

    private static var refs: [EventHotKeyRef] = []
    private static var handler: EventHandlerRef?

    private static func registerKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), runnerHotKey, 1, &spec, nil, &handler)
        // (key, modifiers, id): plain Space / ↑ / Esc work anywhere because another app (a launcher, the Claude app) may already own ⌥Space; the ⌥ versions stay as a fallback.
        let keys: [(Int, Int, UInt32)] = [(kVK_Space, 0, 1), (kVK_UpArrow, 0, 2), (kVK_Escape, 0, 3),
                                          (kVK_Space, optionKey, 1), (kVK_UpArrow, optionKey, 2), (kVK_Escape, optionKey, 3)]
        for k in keys {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(k.0), UInt32(k.1), EventHotKeyID(signature: 0x5757_4B59, id: k.2), GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) }
        }
    }

    private static func unregisterKeys() {
        for r in refs { UnregisterEventHotKey(r) }
        refs = []
        if let h = handler { RemoveEventHandler(h); handler = nil }
    }

    #if SELFTEST
    var selfTestInfo: String { "game=\(phase) score=\(Int(dist / 10)) obstacles=\(obstacles.count) best=\(best) timer=\(timer != nil) keys=\(RunnerGame.refs.count) jumps=\(jumps)" }
    func selfTestKey(_ id: Int) { key(id) }
    #endif
}

private func runnerHotKey(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var id = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    RunnerGame.current?.key(Int(id.id))
    return noErr
}

/// The obstacle art, drawn here as character grids (one grid pixel = 2 pt on screen), with its own small palette.
enum RunnerArt {
    static let smallCactus = [
        "....LG...",
        "....LG...",
        "LG..LG.LG",
        "LG..LG.LG",
        "LGGGLGGGG",
        "LGGGLGGG.",
        "..GGLG...",
        "....LG...",
        "....LG...",
        "....DD...",
    ]
    static let tallCactus = [
        "....LG...",
        "....LG...",
        "....LG...",
        "....LG.LG",
        "LG..LG.LG",
        "LG..LG.LG",
        "LG..LGGGG",
        "LGGGLGGG.",
        "LGGGLG...",
        "..GGLG...",
        "....LG...",
        "....LG...",
        "....DD...",
    ]
    static let rock = [
        "...HHHH...",
        "..HSSSSS..",
        ".HSSSSSSS.",
        "HSSSSSSSSB",
        "SSSSSSSSSB",
        "BBBBBBBBBB",
    ]

    static func image(_ rows: [String]) -> CGImage? {
        let h = rows.count, w = rows.map(\.count).max() ?? 0
        guard w > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                let c: (UInt8, UInt8, UInt8)
                switch ch {
                case "L": c = (129, 199, 132)   // light green
                case "G": c = (56, 142, 60)     // green
                case "D": c = (93, 64, 55)      // pot / soil
                case "H": c = (189, 189, 199)   // stone highlight
                case "S": c = (128, 128, 140)   // stone
                case "B": c = (88, 88, 100)     // stone shade
                default: continue
                }
                let i = (y * w + x) * 4
                bytes[i] = c.0; bytes[i + 1] = c.1; bytes[i + 2] = c.2; bytes[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
