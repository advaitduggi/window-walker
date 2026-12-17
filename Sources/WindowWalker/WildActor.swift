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
    private let body = CALayer(), grass = CALayer()
    private var arts: [String: Art] = [:]
    private var looks: [String: Look] = [:]
    private var walkSize = 32.0
    private var act = 0                        // bumps with every act; an older completion does nothing
    private let barPt: CGFloat
    private(set) var spot: CGFloat = 0         // where it stands, in the window's points (the body's centre)
    private(set) var faceLeft = true
    private(set) var state = "new"

    static let ground: CGFloat = -2            // the walk's canvas bottom sits 2 pt under the bar's lower edge, like the buddy's

    init?(pack: URL, shiny: Bool, screen: NSScreen) {
        plain = pack
        let s = pack.appendingPathComponent("shiny")
        dir = shiny && FileManager.default.fileExists(atPath: s.appendingPathComponent("walk.gif").path) ? s : pack
        barPt = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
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

    private func slide(from a: CGFloat, to b: CGFloat, _ seconds: Double) {
        let m = CABasicAnimation(keyPath: "position.x")
        m.fromValue = a; m.toValue = b; m.duration = seconds
        body.add(m, forKey: "move")
    }

    private func fade(from a: Float, to b: Float, _ seconds: Double, delay: Double = 0) {
        let f = CABasicAnimation(keyPath: "opacity")
        f.fromValue = a; f.toValue = b; f.duration = seconds; f.beginTime = CACurrentMediaTime() + delay; f.fillMode = .both; f.isRemovedOnCompletion = false
        body.add(f, forKey: "fade")
    }

    // MARK: Acts

    /// Grass rustles at the spot, then it walks in from `from` (screen x) and stands, facing the side it came from.
    func enter(at screen: CGFloat, from: CGFloat, still: Bool, done: @escaping () -> Void) {
        spot = screen - window.frame.minX
        let start = from - window.frame.minX
        faceLeft = start > spot   // it walks from where it came towards the spot
        let root = window.contentView!.layer!
        let gw = max(36, width + 6)
        WildSpot.grass(in: grass, width: gw)
        grass.position = CGPoint(x: spot, y: 3 + 3.75)
        root.addSublayer(body); root.addSublayer(grass)
        window.orderFrontRegardless()
        let seconds = still ? 0 : Double(abs(start - spot)) / 55
        quiet { wear("walk") }
        perform("entering", {
            body.opacity = 1
            guard !still else { return }
            slide(from: body.position.x + (start - spot), to: body.position.x, seconds)
            fade(from: 0, to: 1, 0.25)
            let rustle = CAKeyframeAnimation(keyPath: "position.x")
            rustle.values = [0, -2, 2, -2, 2, 0]; rustle.isAdditive = true; rustle.duration = 0.45; rustle.calculationMode = .discrete
            grass.add(rustle, forKey: "rustle")
        }, then: { [weak self] in self?.idle(); done() })
        if still { idle(); done() }
    }

    func idle() {
        act += 1; state = "idle"
        quiet { body.removeAllAnimations(); body.opacity = 1; wear(art("idle") != nil ? "idle" : "walk") }
    }

    /// Turns round, walks off and fades.
    func flee(done: @escaping () -> Void) {
        faceLeft.toggle()
        quiet { body.removeAllAnimations(); wear("walk") }
        perform("fleeing", {
            let from = body.position.x, to = from + (faceLeft ? -80 : 80)
            body.position.x = to
            slide(from: from, to: to, 1.3)
            body.opacity = 0
            fade(from: 1, to: 0, 0.5, delay: 0.8)
            grass.opacity = 0
        }, then: done)
    }

    /// The hurt picture, a knock back and three flickers, then back to idle.
    func hit(low: Bool = false, done: @escaping () -> Void = {}) {
        perform("hit", {
            body.removeAllAnimations()
            wear(low && art("pain") != nil ? "pain" : art("sad") != nil ? "sad" : "walk", times: 1)
            let knock = CAKeyframeAnimation(keyPath: "position.x")
            knock.values = [0, faceLeft ? 6 : -6, 0]; knock.isAdditive = true; knock.duration = 0.25
            body.add(knock, forKey: "knock")
            let flicker = CAKeyframeAnimation(keyPath: "opacity")
            flicker.values = [1, 0.2, 1, 0.2, 1, 0.2, 1]; flicker.calculationMode = .discrete; flicker.duration = 0.5
            body.add(flicker, forKey: "flicker")
        }, then: { [weak self] in self?.idle(); done() })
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

    /// Drawn into a ball that drops, shakes `shakes` times and then clicks shut (`caught`) or lets it out again.
    func ball(shakes: Int = 3, caught: Bool, done: @escaping () -> Void) {
        guard let art = BallLogo.color else { return done() }
        let ball = CALayer()
        ball.name = "wildball"
        ball.contents = art; ball.magnificationFilter = .nearest
        ball.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
        ball.anchorPoint = CGPoint(x: 0.5, y: 0)
        ball.position = CGPoint(x: spot, y: 3)
        let n = max(1, min(shakes, 4)), shakeTime = 0.6
        perform("ball", {
            window.contentView!.layer!.addSublayer(ball)
            let drop = CAKeyframeAnimation(keyPath: "position.y")
            drop.values = [barPt - 6, 3, 10, 3]; drop.keyTimes = [0, 0.6, 0.8, 1]; drop.duration = 0.5
            ball.add(drop, forKey: "drop")
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1; shrink.toValue = 0.05; shrink.duration = 0.3; shrink.fillMode = .forwards; shrink.isRemovedOnCompletion = false
            body.add(shrink, forKey: "shrink")
            body.opacity = 0
            fade(from: 1, to: 0, 0.3)
            let shake = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            shake.values = [0, 0.45, -0.45, 0.25, 0, 0]; shake.duration = shakeTime; shake.repeatCount = Float(n)
            shake.beginTime = CACurrentMediaTime() + 0.6
            ball.add(shake, forKey: "shake")
            let wait = CABasicAnimation(keyPath: "opacity")   // holds the act until the last shake (and the click) is over
            wait.fromValue = 1; wait.toValue = 1; wait.duration = 0.6 + Double(n) * shakeTime + 0.35
            ball.add(wait, forKey: "wait")
        }, then: { [weak self] in
            ball.removeFromSuperlayer()
            guard let self else { return }
            if !caught { self.idle() }
            done()
        })
    }

    /// Gone at once (the buddy hid, or the visit is over). Voids any act in flight.
    func remove() {
        act += 1; state = "gone"
        window.contentView?.layer?.sublayers?.forEach { $0.removeAllAnimations(); $0.removeFromSuperlayer() }
        window.orderOut(nil)
    }

    #if SELFTEST
    var testWindow: NSWindow { window }
    var testInfo: String {
        "actor=\(state) x=\(Int(body.presentation()?.position.x ?? body.position.x)) spot=\(Int(spot)) left=\(faceLeft) size=\(Int(walkSize)) looks=\(looks.keys.sorted().joined(separator: ",")) anims=\((body.animationKeys() ?? []).sorted().joined(separator: ",")) op=\(String(format: "%.1f", body.presentation()?.opacity ?? body.opacity))"
    }
    #endif
}
