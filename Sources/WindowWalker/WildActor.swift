import AppKit

/// The wild Pokémon on the bar (stage E4): its own click-through window over the menu bar, one body layer and a tuft of grass, moved and animated entirely
/// by the render server. It walks in, idles, leaves, takes a hit, faints and shakes in a ball; each act is finished by a Core Animation completion and
/// voided by the next one. Nothing here ticks.
final class WildActor {
    private struct Art { var frames: [CGImage]; var delays: [Double] }
    private struct Look { var size, offset, shift: Double }

    private let dir: URL                       // the pack (or its shiny folder)
    private let plain: URL                     // the normal pack (files a shiny set lacks)
    private let window: NSWindow
    private let body = CALayer(), grass = CALayer(), buddyGrass = CALayer()   // the wild one's tuft and your buddy's: one field
    private var strip: [CALayer] = []          // low grass between the two tufts (split around the notch)
    private var buddyAt: CGFloat?              // your buddy's centre, in the window's points
    let screenFrame: NSRect                    // the display it was made for; on any other the visit ends
    private let notch: (l: CGFloat, r: CGFloat)?
    private var arts: [String: Art] = [:]
    private var looks: [String: Look] = [:]
    private var walkSize = 32.0
    private var act = 0                        // bumps with every act; an older completion does nothing
    private let barPt: CGFloat
    private(set) var spot: CGFloat = 0         // where it stands, in the window's points (the body's centre)
    private(set) var faceLeft = true
    private(set) var state = "new"
    private var lowHP = false                  // under a quarter: the pain stance and a nervous shake

    static let ground: CGFloat = -2            // the walk's canvas bottom sits 2 pt under the bar's lower edge, like the buddy's

    init?(pack: URL, shiny: Bool, screen: NSScreen) {
        plain = pack
        let s = pack.appendingPathComponent("shiny")
        dir = shiny && FileManager.default.fileExists(atPath: s.appendingPathComponent("walk.gif").path) ? s : pack
        barPt = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        screenFrame = screen.frame
        notch = Walker.hardwareNotch()
        window = OverlayWindow(contentRect: NSRect(x: screen.frame.minX, y: screen.frame.maxY - barPt - 3, width: screen.frame.width, height: barPt + 3),
                               styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false; window.ignoresMouseEvents = true
        window.level = .statusBar
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(x: 0, y: 0, width: screen.frame.width, height: barPt + 3))
        v.wantsLayer = true
        window.contentView = v
        guard art("walk") != nil else { return nil }
        body.anchorPoint = CGPoint(x: 0.5, y: 0)
        body.magnificationFilter = .nearest; body.contentsGravity = .resize
        body.opacity = 0
    }

    /// Screen x of the body's centre.
    var screenX: CGFloat { window.frame.minX + spot }
    var width: CGFloat { art("walk").map { CGFloat(walkSize) * CGFloat($0.frames[0].width) / CGFloat(max($0.frames[0].height, 1)) } ?? 32 }

    // MARK: Art and sizes

    private func file(_ key: String) -> URL? {
        for base in [dir, plain] {
            let u = key.hasPrefix("x:") ? base.appendingPathComponent("anims/\(key.dropFirst(2)).gif") : base.appendingPathComponent("\(key).gif")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    private func art(_ key: String) -> Art? {
        if let a = arts[key] { return a }
        guard let u = file(key), let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        var frames: [CGImage] = [], delays: [Double] = []
        for i in 0..<min(CGImageSourceGetCount(src), 120) {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            let p = (CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            frames.append(img)
            delays.append(max((p?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1, 0.03))
        }
        guard !frames.isEmpty else { return nil }
        let a = Art(frames: frames, delays: delays)
        arts[key] = a
        return a
    }

    /// Sizes the walk so its head fits the bar, then lines the standing animations up with it (the same solver the buddy's studio uses), off the main thread.
    func prepare(maxSize: Double, done: @escaping () -> Void) {
        let files = ["walk", "idle", "sleep", "sad", "pain"].compactMap { k in file(k).map { (k, $0.path) } }
        let bar = Double(barPt)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [String: Look] = [:], size = maxSize
            if let walkFile = files.first(where: { $0.0 == "walk" })?.1, let walk = LookSolver.measure(file: walkFile, mirror: false) {
                size = min(maxSize, (bar + 1) / max(walk.topMedian, 0.2))
                found["walk"] = Look(size: size, offset: 0, shift: 0)
                for (k, f) in files where k != "walk" {
                    guard let m = LookSolver.measure(file: f, mirror: false) else { continue }
                    let r = LookSolver.resolve(walk: walk, ratio: LookSolver.metaRatio(walkFile: walkFile, artFile: f), walkSize: size, walkOffset: 0, walkShift: 0, art: m)
                    found[k] = Look(size: r.size, offset: r.offset, shift: r.shift)
                }
            }
            DispatchQueue.main.async {
                guard let self, self.state == "new" else { return }
                self.walkSize = size; self.looks = found
                done()
            }
        }
    }

    /// An animation without a measured look takes the walk's scale (from the pack's facts) and stands on the walk's line.
    private func look(_ key: String) -> Look {
        if let l = looks[key] { return l }
        let ratio = file("walk").flatMap { w in file(key).flatMap { LookSolver.metaRatio(walkFile: w.path, artFile: $0.path) } } ?? 1
        return Look(size: walkSize * ratio, offset: 0, shift: 0)
    }

    /// Puts an animation on the body: the picture, its size and stand height, its facing, and its frames (looping, or `times` over and then held).
    private func wear(_ key: String, times: Float = .infinity) {
        guard let a = art(key) ?? art("walk") else { return }
        let l = look(art(key) == nil ? "walk" : key)
        let h = CGFloat(l.size), w = h * CGFloat(a.frames[0].width) / CGFloat(max(a.frames[0].height, 1))
        // Every sheet is drawn facing right except sleep, which is drawn facing left.
        let mirrored = key == "sleep" ? !faceLeft : faceLeft
        body.removeAnimation(forKey: "frames")
        body.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        body.position = CGPoint(x: spot + CGFloat(l.shift) * w * (mirrored ? -1 : 1), y: Self.ground + 3 + CGFloat(l.offset))   // the window reaches 3 pt under the bar
        body.transform = CATransform3DMakeScale(mirrored ? -1 : 1, 1, 1)
        body.contents = a.frames[0]
        guard a.frames.count > 1 else { return }
        let total = a.delays.reduce(0, +)
        var t = 0.0, keys: [NSNumber] = []
        for d in a.delays { keys.append(NSNumber(value: t / total)); t += d }
        keys.append(1)
        let f = CAKeyframeAnimation(keyPath: "contents")
        f.values = a.frames; f.keyTimes = keys; f.calculationMode = .discrete; f.duration = total
        f.repeatCount = times; f.fillMode = .forwards; f.isRemovedOnCompletion = false
        body.add(f, forKey: "frames")
    }

    private func quiet(_ body: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit() }

    /// Runs `animations` as one act; `then` follows it unless another act (or `remove`) came first. Nothing endless may be added inside: the end would never come.
    private func perform(_ name: String, _ animations: () -> Void, then: @escaping () -> Void) {
        act += 1
        let mine = act
        state = name
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in if let self, self.act == mine { then() } }
        animations()
        CATransaction.commit()
    }

    private func slide(from a: CGFloat, to b: CGFloat, _ seconds: Double, delay: Double = 0) {
        let m = CABasicAnimation(keyPath: "position.x")
        m.fromValue = a; m.toValue = b; m.duration = seconds
        if delay > 0 { m.beginTime = CACurrentMediaTime() + delay; m.fillMode = .backwards }
        body.add(m, forKey: "move")
    }

    private func fade(from a: Float, to b: Float, _ seconds: Double, delay: Double = 0) {
        let f = CABasicAnimation(keyPath: "opacity")
        f.fromValue = a; f.toValue = b; f.duration = seconds; f.beginTime = CACurrentMediaTime() + delay; f.fillMode = .both; f.isRemovedOnCompletion = false
        body.add(f, forKey: "fade")
    }

    // MARK: Acts

    /// Grass rustles at the spot, then it walks in from `from` (screen x) and stands, facing the side it came from.
    func enter(at screen: CGFloat, from: CGFloat, buddy: (x: CGFloat, width: CGFloat), still: Bool, done: @escaping () -> Void) {
        spot = screen - window.frame.minX
        let start = from - window.frame.minX
        faceLeft = start > spot   // it walks from where it came towards the spot
        let root = window.contentView!.layer!
        let gw = max(36, width + 6)
        WildSpot.grass(in: grass, width: gw)
        grass.position = CGPoint(x: spot, y: 2.5)
        root.addSublayer(body); root.addSublayer(grass)
        WildSpot.grass(in: buddyGrass, width: max(36, buddy.width + 6))
        root.addSublayer(buddyGrass)
        placeBuddy(buddy.x)
        window.orderFrontRegardless()
        let seconds = still ? 0 : Double(abs(start - spot)) / 55
        let wait = still ? 0 : 0.45
        if !still { pop("!", atScreen: screen, color: .white) }
        quiet { wear("walk") }
        perform("entering", {
            body.opacity = 1
            guard !still else { return }
            slide(from: body.position.x + (start - spot), to: body.position.x, seconds, delay: wait)
            fade(from: 0, to: 1, 0.25, delay: wait)
            let rustle = CAKeyframeAnimation(keyPath: "position.x")
            rustle.values = [0, -2, 2, -2, 2, 0]; rustle.isAdditive = true; rustle.duration = 0.45; rustle.calculationMode = .discrete
            for tuft in [grass, buddyGrass] + strip { tuft.add(rustle, forKey: "rustle") }
        }, then: { [weak self] in self?.idle(); done() })
        if still { idle(); done() }
    }

    func idle() {
        act += 1; state = "idle"
        quiet {
            body.removeAllAnimations(); body.opacity = 1
            wear(lowHP && art("pain") != nil ? "pain" : art("idle") != nil ? "idle" : "walk")
            if lowHP, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let tremble = CAKeyframeAnimation(keyPath: "position.x")
                tremble.values = [0, -1, 1, 0, 0]; tremble.keyTimes = [0, 0.08, 0.16, 0.24, 1]; tremble.isAdditive = true; tremble.duration = 1.2; tremble.repeatCount = .infinity
                body.add(tremble, forKey: "tremble")
            }
        }
    }

    /// Turns round, walks off and fades.
    func flee(done: @escaping () -> Void) {
        faceLeft.toggle()
        quiet { body.removeAllAnimations(); wear("walk") }
        stopRing()
        perform("fleeing", {
            let from = body.position.x, to = from + (faceLeft ? -80 : 80)
            body.position.x = to
            slide(from: from, to: to, 1.3)
            body.opacity = 0
            fade(from: 1, to: 0, 0.5, delay: 0.8)
            fadeGrass(0.5, delay: 0.6)
        }, then: done)
    }

    /// The hurt picture, a knock back and three flickers, then back to idle.
    func hit(low: Bool = false, slow: Double = 1, done: @escaping () -> Void = {}) {
        perform("hit", {
            body.removeAllAnimations()
            wear(low && art("pain") != nil ? "pain" : art("sad") != nil ? "sad" : "walk", times: 1)
            let knock = CAKeyframeAnimation(keyPath: "position.x")
            knock.values = [0, faceLeft ? 6 : -6, 0]; knock.isAdditive = true; knock.duration = 0.25 * slow
            body.add(knock, forKey: "knock")
            let flicker = CAKeyframeAnimation(keyPath: "opacity")
            flicker.values = [1, 0.2, 1, 0.2, 1, 0.2, 1]; flicker.calculationMode = .discrete; flicker.duration = 0.5 * slow
            body.add(flicker, forKey: "flicker")
        }, then: { [weak self] in self?.idle(); done() })
    }

    /// Out cold but still there: lies down and stays, the grass dimmed.
    func collapse() {
        act += 1; state = "fallen"
        quiet {
            body.removeAllAnimations(); body.opacity = 1
            wear(art("sleep") != nil ? "sleep" : art("pain") != nil ? "pain" : "sad", times: 1)
            allGrass.forEach { $0.opacity = 0.6 }
        }
    }

    /// Lies down (its sleep picture, else the hurt one), sinks and fades.
    func faint(done: @escaping () -> Void) {
        perform("fainting", {
            body.removeAllAnimations()
            wear(art("sleep") != nil ? "sleep" : "sad", times: 1)
            let y = body.position.y
            let sink = CABasicAnimation(keyPath: "position.y")
            sink.fromValue = y; sink.toValue = y - 14; sink.duration = 0.9; sink.beginTime = CACurrentMediaTime() + 0.5; sink.fillMode = .both; sink.isRemovedOnCompletion = false
            body.add(sink, forKey: "sink")
            body.opacity = 0
            fade(from: 1, to: 0, 0.6, delay: 0.8)
        }, then: done)
    }

    /// Its animations: the moods it has and everything under `anims/`.
    var animationNames: [String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: plain.appendingPathComponent("anims").path)) ?? []).compactMap { $0.hasSuffix(".gif") ? String($0.dropLast(4)) : nil }
    }

    private var timings: [String: MoveAnimator.Timing] = [:]
    func timing(_ name: String) -> MoveAnimator.Timing { timings[name] ?? file("x:" + name).map { MoveAnimator.timing(file: $0.path) } ?? MoveAnimator.Timing() }

    /// Reads the pictures a fight uses before it starts, so no hit waits on the disk.
    func preload(_ names: [String]) {
        for k in ["sad", "pain", "sleep", "walk", "idle", "x:Charge"] { _ = art(k) }
        for n in names { _ = art("x:" + n); timings[n] = timing(n) }
    }

    /// One attack: its own animation once (or just the lunge), with a lunge of `lunge` points towards the other side between rush and return.
    func attack(_ name: String?, lunge: CGFloat, timing t: MoveAnimator.Timing) {
        let key = name.map { "x:" + $0 } ?? "walk"
        act += 1
        let mine = act
        state = "attacking"
        quiet { body.removeAllAnimations(); body.opacity = 1; wear(art(key) != nil ? key : "walk", times: 1) }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in if let self, self.act == mine { self.idle() } }
        if lunge != 0, t.total > 0 {
            let a = CAKeyframeAnimation(keyPath: "position.x")
            let d = faceLeft ? -lunge : lunge
            a.values = [0, 0, d, d, 0]; a.isAdditive = true
            a.keyTimes = [0, t.rush / t.total, t.hit / t.total, max(t.back, t.hit) / t.total, 1].map { NSNumber(value: min(max($0, 0), 1)) }
            a.duration = t.total
            body.add(a, forKey: "lunge")
        }
        let hold = CABasicAnimation(keyPath: "opacity"); hold.fromValue = 1; hold.toValue = 1; hold.duration = max(t.total, 0.3)
        body.add(hold, forKey: "hold")   // the act lasts as long as the animation
        CATransaction.commit()
    }

    private var root: CALayer? { window.contentView?.layer }

    /// A number or word that rises over a spot and fades.
    func pop(_ text: String, atScreen x: CGFloat, color: NSColor) {
        guard let root else { return }
        let w = PixelText.width(text, 1.5) + 4
        let img = NSImage(size: NSSize(width: w, height: 13), flipped: false) { _ in
            PixelText.draw(text, at: NSPoint(x: 1, y: 2), px: 1.5, color: color, shadow: NSColor(srgbRed: 0.16, green: 0.12, blue: 0.16, alpha: 1)); return true
        }
        let l = CALayer()
        l.name = "pop"
        l.contents = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
        l.frame = CGRect(x: x - window.frame.minX - w / 2, y: barPt - 14, width: w, height: 13)
        l.opacity = 0
        root.addSublayer(l)
        let rise = CABasicAnimation(keyPath: "position.y"); rise.fromValue = l.position.y - 8; rise.toValue = l.position.y
        let life = CAKeyframeAnimation(keyPath: "opacity"); life.values = [0, 1, 1, 0]; life.keyTimes = [0, 0.15, 0.75, 1]
        let g = CAAnimationGroup(); g.animations = [rise, life]; g.duration = 0.8
        CATransaction.begin(); CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.add(g, forKey: "pop")
        CATransaction.commit()
    }

    /// A few squares of the move's colour that cross the bar (`from` to `to`, screen x) or burst where they are (`from` == `to`).
    func effect(from: CGFloat, to: CGFloat, color: NSColor, seconds: Double, delay: Double = 0) {
        guard let root, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let burst = abs(to - from) < 1
        for i in 0..<(burst ? 7 : 4) {
            let l = CALayer()
            l.name = "fx"
            l.backgroundColor = color.cgColor
            l.borderWidth = 1; l.borderColor = NSColor.white.withAlphaComponent(0.7).cgColor
            let y = barPt * 0.45 + CGFloat((i % 3) - 1) * 4
            l.frame = CGRect(x: from - window.frame.minX - 3, y: y, width: 6, height: 6)
            l.opacity = 0
            root.addSublayer(l)
            let move = CABasicAnimation(keyPath: "position")
            let angle = Double(i) / 7 * 2 * Double.pi
            move.fromValue = NSValue(point: l.position)
            move.toValue = NSValue(point: burst ? NSPoint(x: l.position.x + CGFloat(cos(angle)) * 18, y: y + CGFloat(sin(angle)) * 14) : NSPoint(x: to - window.frame.minX, y: y))
            let life = CAKeyframeAnimation(keyPath: "opacity"); life.values = [0, 1, 1, 0]; life.keyTimes = [0, 0.1, 0.8, 1]
            let g = CAAnimationGroup(); g.animations = [move, life]; g.duration = seconds; g.beginTime = CACurrentMediaTime() + delay + (burst ? 0 : Double(i) * 0.04)
            CATransaction.begin(); CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
            l.add(g, forKey: "fx")
            CATransaction.commit()
        }
    }

    /// Time the ball takes: the flight, the shakes and the click.
    static func ballSeconds(shakes: Int) -> Double { 0.6 + Double(max(0, min(shakes, 3))) * 0.55 + 0.35 }

    /// A ball arcs over from `from` (screen x), takes the Pokémon in, shakes `shakes` times and then clicks shut (`caught`) or lets it out again.
    func throwBall(_ kind: BallLogo.Kind, from: CGFloat, shakes: Int, caught: Bool, done: @escaping () -> Void) {
        guard let root else { return done() }
        let ball = CALayer()
        ball.name = "wildball"
        ball.contents = kind == .poke ? BallLogo.color : BallLogo.variant(kind); ball.magnificationFilter = .nearest
        ball.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
        ball.anchorPoint = CGPoint(x: 0.5, y: 0)
        ball.position = CGPoint(x: spot, y: 3)
        let n = max(0, min(shakes, 3))
        perform("ball", {
            root.addSublayer(ball)
            let path = CGMutablePath()
            let start = CGPoint(x: from - window.frame.minX, y: barPt * 0.3)
            path.move(to: start)
            path.addQuadCurve(to: CGPoint(x: spot, y: 3), control: CGPoint(x: (start.x + spot) / 2, y: barPt))
            let arc = CAKeyframeAnimation(keyPath: "position"); arc.path = path; arc.duration = 0.45
            ball.add(arc, forKey: "arc")
            let spin = CABasicAnimation(keyPath: "transform.rotation.z"); spin.fromValue = 0; spin.toValue = spot > start.x ? -12.5 : 12.5; spin.duration = 0.45
            ball.add(spin, forKey: "spin")
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1; shrink.toValue = 0.05; shrink.duration = 0.2; shrink.beginTime = CACurrentMediaTime() + 0.45; shrink.fillMode = .forwards; shrink.isRemovedOnCompletion = false
            body.add(shrink, forKey: "shrink")
            body.opacity = 0
            fade(from: 1, to: 0, 0.2, delay: 0.45)
            if n > 0 {
                let shake = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                shake.values = [0, 0.45, -0.45, 0.25, 0, 0]; shake.duration = 0.55; shake.repeatCount = Float(n)
                shake.beginTime = CACurrentMediaTime() + 0.7
                ball.add(shake, forKey: "shake")
            }
            let tint = kind == .master ? NSColor(srgbRed: 0.72, green: 0.45, blue: 0.95, alpha: 1) : kind == .great ? NSColor(srgbRed: 0.35, green: 0.62, blue: 0.98, alpha: 1) : NSColor(srgbRed: 0.95, green: 0.35, blue: 0.30, alpha: 1)
            for i in 0..<n { self.effect(from: self.screenX - 0.5, to: self.screenX, color: tint, seconds: 0.35, delay: 0.75 + Double(i) * 0.55) }
            let wait = CABasicAnimation(keyPath: "opacity")   // holds the act until the last shake and the click are over
            wait.fromValue = 1; wait.toValue = 1; wait.duration = Self.ballSeconds(shakes: n)
            ball.add(wait, forKey: "wait")
        }, then: { [weak self] in
            guard let self else { return }
            if caught { self.effect(from: self.screenX - 0.5, to: self.screenX, color: NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1), seconds: 0.5); self.state = "caught" }
            else { ball.removeFromSuperlayer(); self.idle() }
            done()
        })
    }

    /// The caught ball flies from the grass to the pokéball in the menu bar (`icon`, screen point) and goes in with a small gold burst.
    func stow(to icon: NSPoint) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let ball = root?.sublayers?.last(where: { $0.name == "wildball" }) else { return }
        let from = ball.position, to = CGPoint(x: icon.x - window.frame.minX, y: icon.y - window.frame.minY - ball.bounds.height / 2)
        let path = CGMutablePath()
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: barPt - 4))   // stays inside the bar
        let fly = CAKeyframeAnimation(keyPath: "position"); fly.path = path; fly.duration = 0.7; fly.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let spin = CABasicAnimation(keyPath: "transform.rotation.z"); spin.fromValue = 0; spin.toValue = to.x > from.x ? -18.8 : 18.8; spin.duration = 0.7
        let gone = CAKeyframeAnimation(keyPath: "opacity"); gone.values = [1, 1, 0]; gone.keyTimes = [0, 0.92, 1]; gone.duration = 0.7
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            ball.removeFromSuperlayer()
            self.effect(from: icon.x - 0.5, to: icon.x, color: NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1), seconds: 0.4)
        }
        ball.removeAllAnimations()
        ball.position = to
        ball.opacity = 0
        ball.add(fly, forKey: "fly"); ball.add(spin, forKey: "spin"); ball.add(gone, forKey: "gone")
        CATransaction.commit()
    }

    private var allGrass: [CALayer] { [grass, buddyGrass] + strip }

    /// Your buddy stands at `x` (screen): its tuft moves there and the low grass between the two is laid again. Called when something moved it.
    func placeBuddy(_ x: CGFloat) {
        let at = x - window.frame.minX
        guard at != buddyAt, let root = window.contentView?.layer else { return }
        buddyAt = at
        quiet {
            buddyGrass.position = CGPoint(x: at, y: 2.5)
            strip.forEach { $0.removeFromSuperlayer() }
            strip = []
            // From the inner edge of one tuft to the inner edge of the other, never across the notch (nothing there has pixels).
            let lo = min(at + buddyGrass.bounds.width / 2, spot + grass.bounds.width / 2), hi = max(at - buddyGrass.bounds.width / 2, spot - grass.bounds.width / 2)
            guard hi - lo >= 4 else { return }
            var parts = [(lo, hi)]
            if let n = notch, n.r > lo, n.l < hi { parts = [(lo, min(n.l, hi)), (max(n.r, lo), hi)].filter { $0.1 - $0.0 >= 4 } }
            for (a, b) in parts {
                let l = CALayer()
                WildSpot.grass(in: l, width: b - a)
                l.bounds.size.height = 3   // only the low blades between them
                l.position = CGPoint(x: (a + b) / 2, y: 1.5)
                root.insertSublayer(l, at: 0)
                strip.append(l)
            }
        }
    }

    private func fadeGrass(_ seconds: Double, delay: Double = 0) {
        for tuft in allGrass {
            tuft.opacity = 0
            let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 1; f.toValue = 0; f.duration = seconds; f.beginTime = CACurrentMediaTime() + delay; f.fillMode = .backwards
            tuft.add(f, forKey: "fade")
        }
    }

    /// The visit is over while everything is still on screen (a catch, a faint): what is left fades, then the window goes.
    func leave() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return remove() }
        act += 1; state = "leaving"
        CATransaction.begin()
        CATransaction.setCompletionBlock { [self] in if state == "leaving" { remove() } }
        fadeGrass(0.4)
        for l in [body] + (window.contentView?.layer?.sublayers?.filter { $0.name == "wildball" } ?? []) {
            let shown = l.presentation()?.opacity ?? l.opacity
            l.opacity = 0
            let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = shown; f.toValue = 0; f.duration = 0.4
            l.add(f, forKey: "fade")
        }
        CATransaction.commit()
    }

    /// Gone at once (the buddy hid, or the visit is over). Voids any act in flight.
    func remove() {
        act += 1; state = "gone"
        window.contentView?.layer?.sublayers?.forEach { $0.removeAllAnimations(); $0.removeFromSuperlayer() }
        strip = []; buddyAt = nil
        window.orderOut(nil)
    }

    // MARK: Spectacle (battle polish): every layer here is named `fx`, `ring` or `tint`, removes itself, and `remove()` takes what is left

    private var motion: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func once(_ layer: CALayer, _ animation: CAAnimation, at index: UInt32? = nil) {
        guard let root else { return }
        if let index { root.insertSublayer(layer, at: index) } else { root.addSublayer(layer) }
        CATransaction.begin()
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        layer.add(animation, forKey: "once")
        CATransaction.commit()
    }

    /// The battle's opening: two rows of dark stripes run in from both ends of the bar, meet over the fight and open again. Returns how long it takes.
    @discardableResult
    func sweep(at screen: CGFloat, gold: Bool) -> Double {
        let total = gold ? 0.9 : 0.6
        guard motion, root != nil else { return 0 }
        let mid = screen - window.frame.minX, width = window.frame.width
        let color = gold ? NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 0.95) : NSColor(srgbRed: 0.10, green: 0.07, blue: 0.11, alpha: 0.95)
        for row in 0..<2 {
            for side in 0..<2 {
                let l = CALayer()
                l.name = "fx"
                l.backgroundColor = color.cgColor
                l.anchorPoint = CGPoint(x: side == 0 ? 0 : 1, y: 0.5)
                l.position = CGPoint(x: side == 0 ? 0 : width, y: barPt * (row == 0 ? 0.3 : 0.68))
                let reach = side == 0 ? mid + CGFloat(row) * 10 : width - mid + CGFloat(row) * 10
                l.bounds = CGRect(x: 0, y: 0, width: 0, height: 5)
                let a = CAKeyframeAnimation(keyPath: "bounds.size.width")
                a.values = [0, reach, reach, 0]; a.keyTimes = [0, 0.45, 0.6, 1]; a.duration = total
                once(l, a)
            }
        }
        return total
    }

    /// Freezes the body for a beat (a hit stop). `thaw` always follows.
    func freeze() {
        let t = body.convertTime(CACurrentMediaTime(), from: nil)
        body.speed = 0; body.timeOffset = t
    }
    func thaw() { body.speed = 1; body.timeOffset = 0; body.beginTime = 0 }

    /// A three-step shake of the Pokémon and its grass.
    func shake() {
        guard motion else { return }
        for l in [body, grass] {
            let a = CAKeyframeAnimation(keyPath: "position.x")
            a.values = [4, -3, 2, 0]; a.isAdditive = true; a.duration = 0.18; a.calculationMode = .discrete
            l.add(a, forKey: "shake")
        }
    }

    /// The attacker swells for a beat (crits and super-effective hits).
    func swell() {
        guard motion else { return }
        let a = CAKeyframeAnimation(keyPath: "bounds.size")
        let s = body.bounds.size
        a.values = [NSValue(size: NSSize(width: s.width * 1.15, height: s.height * 1.15))]; a.duration = 0.16
        body.add(a, forKey: "swell")
    }

    /// A square ring in the move's colour growing out of a spot, and a faint wash of it across the bar behind the fighters.
    func shock(at screen: CGFloat, color: NSColor, rings: Int, gold: Bool, slow: Double = 1, dim: Bool = false) {
        guard root != nil else { return }
        let x = screen - window.frame.minX
        let tint = CALayer()
        tint.name = "tint"
        tint.frame = CGRect(x: 0, y: 0, width: window.frame.width, height: barPt + 3)
        tint.backgroundColor = (dim ? NSColor.black : color).cgColor
        tint.opacity = 0
        let wash = CAKeyframeAnimation(keyPath: "opacity"); wash.values = [0, dim ? 0.28 : 0.18, 0]; wash.duration = dim ? 1.2 : 0.15 * slow
        once(tint, wash, at: 0)
        guard motion else { return }
        var colors = Array(repeating: color, count: max(1, rings))
        if gold { colors.append(NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1)) }
        for (i, c) in colors.enumerated() {
            let l = CALayer()
            l.name = "ring"
            l.borderColor = c.cgColor; l.borderWidth = 2
            l.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
            l.position = CGPoint(x: x, y: barPt * 0.45)
            l.opacity = 0
            let grow = CABasicAnimation(keyPath: "bounds.size"); grow.fromValue = NSValue(size: NSSize(width: 6, height: 6)); grow.toValue = NSValue(size: NSSize(width: 46, height: 30))
            let life = CAKeyframeAnimation(keyPath: "opacity"); life.values = [1, 1, 0]
            let g = CAAnimationGroup(); g.animations = [grow, life]; g.duration = 0.35 * slow; g.beginTime = CACurrentMediaTime() + Double(i) * 0.09
            once(l, g)
        }
    }

    // The catch ring: a ring that closes on the Pokémon; the throw is better the smaller it is when you press.
    static let ringStart: CGFloat = 1, ringEnd: CGFloat = 0.15
    private var ring: CALayer?
    func catchRing(seconds: Double, loops: Int) {
        guard let root else { return }
        stopRing()
        let l = CALayer()
        l.name = "ring"
        l.borderColor = NSColor.white.cgColor; l.borderWidth = 2; l.cornerRadius = barPt / 2
        l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.8; l.shadowRadius = 1; l.shadowOffset = .zero
        l.bounds = CGRect(x: 0, y: 0, width: barPt, height: barPt)
        l.position = CGPoint(x: spot, y: barPt * 0.5)
        root.addSublayer(l)
        ring = l
        let shrink = CABasicAnimation(keyPath: "transform.scale"); shrink.fromValue = Self.ringStart; shrink.toValue = Self.ringEnd; shrink.duration = seconds
        shrink.repeatCount = Float(loops); shrink.fillMode = .forwards; shrink.isRemovedOnCompletion = false
        l.add(shrink, forKey: "shrink")
    }
    /// The ring's size on screen right now (1 = just appeared).
    var ringScale: CGFloat { ring.flatMap { ($0.presentation()?.value(forKeyPath: "transform.scale") as? NSNumber).map { CGFloat($0.doubleValue) } } ?? Self.ringStart }
    func stopRing() { let l = ring; ring = nil; l?.removeFromSuperlayer() }

    /// The click of a catch: a gold flash along the grass (and a gold ring for a shiny).
    func goldFlash(shiny: Bool) {
        let gold = NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1)
        for tuft in allGrass {
            let l = CALayer()
            l.name = "fx"
            l.frame = tuft.frame
            l.backgroundColor = gold.cgColor
            l.opacity = 0
            let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [0, 0.9, 0, 0.6, 0]; a.duration = 0.5
            once(l, a)
        }
        if shiny { shock(at: screenX, color: gold, rings: 2, gold: true, slow: 2) }
    }

    /// Under a quarter of its HP it looks the part (from the next idle on).
    func setLow(_ low: Bool) {
        guard low != lowHP else { return }
        lowHP = low
        if state == "idle" { idle() }
    }

    /// Your buddy's after-image on a lunge: three fading copies of its picture following the same path (they live in this window).
    func trail(_ image: CGImage, size: CGSize, bottom: CGFloat, mirrored: Bool, from: CGFloat, to: CGFloat, start: Double, seconds: Double) {
        guard motion, root != nil else { return }
        for i in 1...3 {
            let l = CALayer()
            l.name = "fx"
            l.contents = image; l.magnificationFilter = .nearest
            l.bounds = CGRect(origin: .zero, size: size)
            l.anchorPoint = CGPoint(x: 0.5, y: 0)
            l.position = CGPoint(x: from - window.frame.minX, y: bottom - window.frame.minY)
            l.transform = CATransform3DMakeScale(mirrored ? -1 : 1, 1, 1)
            l.opacity = 0
            let move = CABasicAnimation(keyPath: "position.x"); move.fromValue = from - window.frame.minX; move.toValue = to - window.frame.minX
            let life = CAKeyframeAnimation(keyPath: "opacity"); life.values = [0.42 - 0.1 * Double(i), 0]
            let g = CAAnimationGroup(); g.animations = [move, life]; g.duration = seconds; g.beginTime = CACurrentMediaTime() + start + 0.035 * Double(i)
            once(l, g, at: 0)
        }
    }

    /// The enemy shows its hand: the first beat of its charge (or the move's own animation) and a "!".
    func telegraph(_ name: String?) {
        let key = art("x:Charge") != nil ? "x:Charge" : name.map { "x:" + $0 } ?? "walk"
        act += 1
        let mine = act
        state = "telegraph"
        quiet { body.removeAllAnimations(); body.opacity = 1; wear(art(key) != nil ? key : "walk", times: 1) }
        pop("!", atScreen: screenX, color: NSColor(srgbRed: 0.97, green: 0.76, blue: 0.14, alpha: 1))
        Scheduler.after(0.8, owner: "Wild.telegraph") { [weak self] in if let self, self.act == mine { self.idle() } }
    }

    #if SELFTEST
    var testWindow: NSWindow { window }
    var testInfo: String {
        let rel = { (l: CALayer) in "\(Int(l.frame.minX))..\(Int(l.frame.maxX))" }
        return "tufts=\(buddyGrass.superlayer != nil ? rel(buddyGrass) : "-")|\(grass.superlayer != nil ? rel(grass) : "-") strip=\(strip.map(rel).joined(separator: ",")) " +
        "fx=\((window.contentView?.layer?.sublayers ?? []).compactMap(\.name).filter { ["fx", "ring", "tint", "pop"].contains($0) }.count) actor=\(state) x=\(Int(body.presentation()?.position.x ?? body.position.x)) spot=\(Int(spot)) left=\(faceLeft) size=\(Int(walkSize)) looks=\(looks.keys.sorted().joined(separator: ",")) anims=\((body.animationKeys() ?? []).sorted().joined(separator: ",")) op=\(String(format: "%.1f", body.presentation()?.opacity ?? body.opacity))"
    }
    #endif
}
