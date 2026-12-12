import AppKit

// MARK: - Overlay window

class OverlayWindow: NSWindow {
    // Keep the window where we put it, even over the menu bar area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// How much a one-shot bubble matters. A higher tier is never replaced by a lower one while it shows, and a quiet one is dropped
/// if anything louder showed in the last second.
enum BubbleTier: Int, Comparable {
    case quiet, normal, urgent
    static func < (a: BubbleTier, b: BubbleTier) -> Bool { a.rawValue < b.rawValue }
}

/// A condition that lasts (the Mac running hot or short on memory): no bubble, the sprite just looks and moves differently.
enum AmbientLook { case none, hot, strained }

/// Depth of the explicit CATransactions this app has open (main thread only): `layout()` must not flush inside an outer one.
private(set) var txDepth = 0
func txBegin() { CATransaction.begin(); txDepth += 1 }
func txCommit() { txDepth = max(0, txDepth - 1); CATransaction.commit() }

final class Walker {
    let window: OverlayWindow
    let spriteLayer = CALayer()
    var sprite: Sprite
    var speed: CGFloat
    var flipped = false   // true if the GIF faces left
    var currentWidth: CGFloat = -1
    var lastFrame = NSRect.null

    var wander = false    // stroll with random stops instead of a steady back-and-forth
    var onWalked: ((CGFloat) -> Void)?   // distance walked (points), reported whenever the timeline is flushed

    /// One stretch of the walk timeline: a walk from `from` to `to` (left-edge x), or a pause when they are equal.
    private enum LegKind { case move, portalIn, jump, portalOut }
    private struct Leg { var dur: Double; var from: CGFloat; var to: CGFloat; var kind: LegKind = .move }

    /// Timeline of the running walk (one loop of legs), so a rebuild (speed/size change, resize) can continue
    /// from the sprite's position and the distance walked can be worked out after the fact.
    private struct WalkState {
        var start: CFTimeInterval   // media time at which the loop began
        var period: Double
        var legs: [Leg]
        var once = false            // a single pass (the stroll after a wake-up) instead of a loop

        var lap: CGFloat { legs.reduce(0) { $0 + ($1.kind == .jump ? 0 : abs($1.to - $1.from)) } }   // a portal jump is not walking

        /// Distance walked between two times (seconds since `start`).
        func travelled(from t0: Double, to t1: Double) -> CGFloat {
            func total(_ t: Double) -> CGFloat {
                let t = once ? min(t, period) : t
                guard t > 0 else { return 0 }
                let loops = (t / period).rounded(.down)
                var rem = t - loops * period
                var d = CGFloat(loops) * lap
                for l in legs where rem > 0 && l.dur > 0 {
                    let take = min(rem, l.dur)
                    d += abs(l.to - l.from) * CGFloat(take / l.dur)
                    rem -= take
                }
                return d
            }
            return total(t1) - total(t0)
        }
    }
    private var walk: WalkState?

    /// One built walk, as the layers that ride along with it need it (the sprite's x and its flip timeline).
    private struct Track {
        var xs: [CGFloat]; var times: [Double]; var period: Double; var once: Bool
        var flipV: [CGFloat]; var flipKeys: [NSNumber]
    }
    private var statsMark: CFTimeInterval?   // media time up to which distance has been reported; nil while hidden
#if SELFTEST
    private var pendingBadge: (art: BubbleArt?, facing: CGFloat?, duration: Double)? { didSet { WWLog.flag("pendingBadge", oldValue, pendingBadge) } }   // a bubble asked for during a recall / release waits for the buddy
#else
    private var pendingBadge: (art: BubbleArt?, facing: CGFloat?, duration: Double)?   // a bubble asked for during a recall / release waits for the buddy
#endif
#if SELFTEST
    private var transitioning = false { didSet { WWLog.flag("transitioning", oldValue, transitioning); if oldValue, !transitioning, let p = pendingBadge { pendingBadge = nil; if window.isVisible, !asleep { puffBadge(p.art, facing: p.facing, duration: p.duration) } } } }        // a recall / release is playing: layout must not start the walk
#else
    private var transitioning = false { didSet { if oldValue, !transitioning, let p = pendingBadge { pendingBadge = nil; if window.isVisible, !asleep { puffBadge(p.art, facing: p.facing, duration: p.duration) } } } }        // a recall / release is playing: layout must not start the walk
#endif
    var cueCounter = 0                   // monotonic cue ids (Events.swift)
    private var generation = 0               // invalidates the completion of a superseded recall / release
    private var badge: CALayer?

    // Night nap
#if SELFTEST
    private(set) var asleep = false { didSet { WWLog.flag("asleep", oldValue, asleep) } }
#else
    private(set) var asleep = false
#endif
    private var night = false               // it is currently sleeping hours (set by the app delegate)
#if SELFTEST
    private var stirring = false { didSet { WWLog.flag("stirring", oldValue, stirring) } }            // woken by a click and strolling; goes back to sleep afterwards if still night
#else
    private var stirring = false            // woken by a click and strolling; goes back to sleep afterwards if still night
#endif
    private var sleepX: CGFloat = 0         // left edge of the sleeping sprite
    private var sleepRight = true           // heading when it dozed off
    private var zzz: CALayer?
    private var pauseBubbles: [CALayer] = []   // "…" / "?" bubbles that appear while wandering pauses
    private var walkID = 0                  // invalidates the completion of a stroll that was replaced

    // Looks (global switches): a soft ground shadow that leans with the sun, and footprints that fade behind the sprite.
    var groundShadow = true
    var footprints = true
    private var shadowLayer: CALayer?
    private var footBox: CALayer?
    private(set) var footCount = 0          // footprint spots of the running walk (the self-test reads it)

    // Sleeping in the notch (needs the notch portals' span, so their position / width settings apply).
    var notchBed = true
#if SELFTEST
    private var tucking = false { didSet { WWLog.flag("tucking", oldValue, tucking) } }             // walking to the notch to sleep in it
#else
    private var tucking = false             // walking to the notch to sleep in it
#endif
#if SELFTEST
    private(set) var inBed = false { didSet { WWLog.flag("inBed", oldValue, inBed) } }          // asleep inside the notch: the hardware hides the sprite, only the z's show
#else
    private(set) var inBed = false          // asleep inside the notch: the hardware hides the sprite, only the z's show
#endif
    private var bedLeft = true              // the edge of the notch it went in at (and comes out of)
    private var bedEdge: CGFloat = 0

    /// The clipping layer standing in for the window's old per-animation rectangle (see `layout`); everything is drawn inside it.
    private let stage = CALayer()
    private var stageFrame = NSRect.zero
    private var stageLayer: CALayer? { stage }

    /// Core Animation animates every change of a layer's property on its own (a 0.25 s cross-fade of `contents`, a slide of `position` or `bounds`) unless
    /// told not to. For the buddy that shows as a ghost: the old picture fading out behind the new one, or the sprite sliding in from where it was.
    /// Everything here is animated on purpose by explicit animations, so the sprite and its shadow take no implicit ones at all, whoever changes them.
    static let noImplicit: [String: CAAction] = Dictionary(uniqueKeysWithValues: ["contents", "contentsRect", "contentsScale", "bounds", "position", "anchorPoint", "transform",
                                                                                   "opacity", "hidden", "backgroundColor", "shadowOpacity", "shadowRadius", "shadowOffset", "shadowColor"].map { ($0, NSNull()) })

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

        spriteLayer.actions = Walker.noImplicit
        spriteLayer.bounds = CGRect(origin: .zero, size: sprite.size)
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.contentsScale = NSScreen.screens.first?.backingScaleFactor ?? 2   // the scale the frames were decoded for (the primary display's)
        spriteLayer.magnificationFilter = .nearest   // keeps pixel art crisp
        spriteLayer.contents = sprite.frames[0]
        stage.masksToBounds = true
        stage.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull()]
        view.layer?.addSublayer(stage)
        stage.addSublayer(spriteLayer)
        startFrameAnimation()
    }

#if SELFTEST
    private var napTransition = false { didSet { WWLog.flag("napTransition", oldValue, napTransition) } }           // goToSleep is running: no idle mix may be built for the sprite that is about to sleep
#else
    private var napTransition = false           // goToSleep is running: no idle mix may be built for the sprite that is about to sleep
#endif
#if SELFTEST
    private var idleMix = false { didSet { WWLog.flag("idleMix", oldValue, idleMix) } }                 // the frame animation is the walk / idle mix (see idleMixAnimation)
#else
    private var idleMix = false                 // the frame animation is the walk / idle mix (see idleMixAnimation)
#endif
    private var restCache: [Sprite]?
    private var restCanvas = CGSize.zero      // the walk canvas the cached rest pictures were placed on
    var extraLoader: ((String) -> Sprite?)?     // a pack's other animations by name (Rotate, Swing, ...)
    var extraNames: [String] = []
    /// The animation the user picked for an event of this buddy (Settings > Events): a variation key ("cheer", "sad", "x:Attack"...), or nil for the usual one.
    var eventChoice: ((String) -> String?)?
    private func chosenState(_ event: String) -> PackState? { eventChoice?(event).flatMap { PackState(rawValue: $0) } }
    /// A variation key as a gesture name: the studio's Hop is the pack's cheer art, an extra is its own name, any other mood is "@mood".
    private static func gestureName(_ key: String) -> String {
        if key == "cheer" { return "Hop" }
        if key.hasPrefix("x:") { return String(key.dropFirst(2)) }
        return "@" + key
    }
    /// The buddy's own pick for the pauses of a walk (one animation instead of the idle art and the random calm ones), if it has the art.
    func eventsChanged() { restCache = nil; restartWalk() }
    private static let restExtras = ["Rotate", "Swing", "Emit", "Shoot", "Strike", "Appeal", "Twirl", "Eat"]   // calm-looking ones, for variety at stops

    /// A pack's idle picture, for the moments the buddy stands still during a walk (nil for a plain sprite or a pack without idle art).
    /// The pictures a pause may show, each with its variation key (the user's "stops" pick, else idle plus up to three calm extras).
    private func restSources() -> [(sprite: Sprite, key: String)] {
        var out: [(sprite: Sprite, key: String)] = []
        if let k = eventChoice?("stops") {   // the user's pick for the pauses
            if let st = PackState(rawValue: k), let sp = packLoader?(st), !sp.frames.isEmpty { out = [(sp, k)] }
            else if k.hasPrefix("x:"), let sp = extraLoader?(String(k.dropFirst(2))), !sp.frames.isEmpty { out = [(sp, k)] }
        }
        if out.isEmpty {
            if let i = packLoader?(.idle), !i.frames.isEmpty { out.append((i, "idle")) }
            if !out.isEmpty, let load = extraLoader {   // up to three of the pack's other animations, so the stops are not always the same
                for n in Self.restExtras.filter(extraNames.contains).shuffled().prefix(3) { if let s = load(n), !s.frames.isEmpty { out.append((s, "x:" + n)) } }
            }
        }
        return out
    }

    /// Every picture is put on one canvas at the size and stand height the studio gave its animation (`Sprite.placed`), whole (see below), so the layer
    /// never stretches an animation sized for another canvas (Attack at 1.6x the walk) into the walk's bounds.
    private func restSprites() -> [Sprite] {
        let canvas = CGSize(width: max(sprite.layerWidth ?? sprite.size.width, canvasWidth), height: sprite.size.height)   // the walk layer's canvas
        if let c = restCache, restCanvas == canvas { return c }
        let out = restSources()
        let walkOffset = artOffset ?? spriteOffset
        // A pause picture keeps the size and stand height the studio gave it, whole: the working canvas grows (equally up and down, the layer shows its
        // centre, so the walk's own pictures stay exactly where they are) by as much as the biggest picture sticks out above or below the walk's canvas,
        // and it is as wide as the widest picture. The layer does not clip; only the stage does.
        let lifts = out.map { (metricsProvider?($0.key).offset ?? walkOffset) - walkOffset }
        var grow: CGFloat = 0, wide = canvas.width
        for (it, lift) in zip(out, lifts) {
            grow = max(grow, it.sprite.size.height + lift - canvas.height, -lift)
            wide = max(wide, it.sprite.size.width)
        }
        let big = CGSize(width: wide, height: canvas.height + 2 * grow)
        let placed = zip(out, lifts).map { it, lift in it.sprite.placed(on: big, lift: lift + grow, scale: it.sprite.pixelScale) }
        restCache = placed; restCanvas = canvas
        return placed
    }

    /// One frame animation over the whole walk: the walking pictures while it moves and, wherever it stops (the pauses of a wander or a
    /// stroll), the pack's idle pictures, in the same facing. Still render-server work: nothing runs between pauses. nil when there is
    /// nothing to mix (no idle art, no pauses) or the walk is so long that the animation would be huge.
    private func idleMixAnimation(legs: [Leg], period: Double, once: Bool) -> CAKeyframeAnimation? {
        guard !asleep, !napTransition, !sprite.frames.isEmpty, legs.contains(where: { $0.to == $0.from && $0.dur >= 0.4 }), case let rest = restSprites(), !rest.isEmpty else { return nil }
        var segs: [(pause: Bool, start: Double, end: Double)] = []
        var t = 0.0
        for l in legs {
            let pause = l.to == l.from && l.dur >= 0.4
            if let last = segs.last, last.pause == pause { segs[segs.count - 1].end = t + l.dur } else { segs.append((pause, t, t + l.dur)) }
            t += l.dur
        }
        var values: [CGImage] = [], times: [NSNumber] = []
        let rate = max(animationRate, 0.1)
        for s in segs {
            let src = s.pause ? (rest.randomElement() ?? sprite) : sprite   // each stop picks idle or one of the extras
            var ft = s.start, i = 0
            while ft < s.end - 0.001 {
                values.append(src.frames[i % src.frames.count]); times.append(NSNumber(value: ft / period))
                ft += max(src.delays[i % src.delays.count], 0.04) / rate
                i += 1
                if values.count > 6000 { return nil }
            }
        }
        guard values.count > 1 else { return nil }
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = values; a.keyTimes = times; a.calculationMode = .discrete
        a.duration = period
        a.repeatCount = once ? 1 : .infinity
        if once { a.fillMode = .forwards; a.isRemovedOnCompletion = false }
        return a
    }

    private var framesStamp: CFTimeInterval = 0, framesOffset: Double = 0   // when the picture animation began and where in its loop (local seconds)
    func startFrameAnimation(startFrame: Int = 0) {
        guard !asleep, !napTransition, let a = frameAnimation(for: sprite, startFrame: startFrame) else { return }
        spriteLayer.add(a, forKey: "frames")
        framesStamp = CACurrentMediaTime(); framesOffset = a.timeOffset
    }

    /// Real seconds until the walk's pictures reach picture `frame` (nil when the walk is not simply looping its own pictures).
    private func secondsUntilWalkFrame(_ frame: Int) -> Double? {
        guard !idleMix, !asleep, !packArtShown, let base = baseSprite, base.delays.indices.contains(frame), spriteLayer.animation(forKey: "frames") != nil else { return nil }
        let period = base.delays.reduce(0, +), rate = max(animationRate, 0.01)
        guard period > 0 else { return nil }
        let phase = (Double(CACurrentMediaTime() - framesStamp) * rate + framesOffset).truncatingRemainder(dividingBy: period)
        let target = base.delays[..<frame].reduce(0, +)
        var wait = target - phase
        if wait < 0 { wait += period }
        return wait / rate
    }


    /// The walk as legs, starting at `x0` (the sprite's left edge) heading right or left.
    private func legs(from x0: CGFloat, right: Bool, dist: CGFloat, stroll: Bool = false) -> [Leg] {
        func leg(_ from: CGFloat, _ to: CGFloat) -> Leg { Leg(dur: Double(abs(to - from) / (speed * speedFactor * ambientSpeed * (claude == .working ? 1.7 : (focusOn ? 1.4 : 1)))), from: from, to: to) }   // hurries while Claude works
        if (wander && claude == .none && !focusOn) || stroll {
            var out: [Leg] = []
            var x = x0, goRight = right
            let minLen = min(60, dist / 2)
            for i in 0..<Int.random(in: stroll ? 2...3 : 10...16) {
                var room = goRight ? dist - x : x
                if room < minLen || (i > 0 && Double.random(in: 0..<1) < 0.35) { goRight.toggle(); room = goRight ? dist - x : x }
                guard room >= 1 else { continue }
                let len = CGFloat.random(in: min(minLen, room)...min(room, stroll ? 250 : 400))
                let to = goRight ? x + len : x - len
                out.append(leg(x, to))
                x = to
                if Double.random(in: 0..<1) < 0.6 { out.append(Leg(dur: .random(in: 1.5...5), from: x, to: x)) }   // stop and idle
            }
            if !out.isEmpty {
                if abs(x - x0) > 1 { out.append(leg(x, x0)) }   // close the loop where it began...
                out.append(Leg(dur: 1, from: x0, to: x0))       // ...and rest there, which is where the seam turn happens
                return out
            }
        }
        // Steady: out to one end, across to the other, back to the start.
        let end = right ? dist : 0, other = right ? 0 : dist
        return [(x0, end), (end, other), (other, x0)].filter { abs($0.1 - $0.0) > 0.5 }.map { leg($0.0, $0.1) }
    }

    /// Walks along the bar (back and forth, or wandering), turning at each reversal. Runs entirely in the render server.
    /// `resume` (real x of the sprite's left edge + heading) continues from where the sprite was.
    func startWalk(width: CGFloat, resume: (x: CGFloat, right: Bool)? = nil, once: Bool = false) {
        buildWalk(width: width, resume: resume, once: once, tuck: nil)
    }

    private func noActions(_ body: () -> Void) {
        txBegin(); CATransaction.setDisableActions(true)
        body()
        txCommit()
    }

    /// `tuck`: the legs of the walk into the notch's bed (see `tryBed`), used instead of the usual itinerary.
    private func buildWalk(width: CGFloat, resume: (x: CGFloat, right: Bool)?, once: Bool, tuck: [Leg]?) {
        // One transaction around the whole rebuild: the layer is parked at the left edge while the old animations are removed, and a nested
        // `noActions` commit used to send that state to the screen on its own (a ghost at the far left for a frame) before the new walk was added.
        txBegin(); CATransaction.setDisableActions(true)
        defer { txCommit() }
        buildWalkBody(width: width, resume: resume, once: once, tuck: tuck)
    }

    private func buildWalkBody(width: CGFloat, resume: (x: CGFloat, right: Bool)?, once: Bool, tuck: [Leg]?) {
        flushStats()
        walkID += 1
        let id = walkID
        stirring = once && tuck == nil
        tucking = tuck != nil
        if idleMix { spriteLayer.removeAnimation(forKey: "frames"); idleMix = false }   // the previous walk's mix of walking and idle pictures
        if !asleep, spriteLayer.animation(forKey: "frames") == nil { startFrameAnimation() }   // whatever removed it, a walking sprite always animates
        clearPauseBubbles()
        clearMusic()
        clearClaude()
        clearBuild()
        clearFocus()
        clearAxis()
        let resume = resume ?? holdPoint   // coming out of a wait: carry on from where it stood
        holdPoint = nil
        let sw = sprite.size.width
        let dist = max(width - sw, 0)
        let dir: CGFloat = flipped ? -1 : 1
        removeWalkAnimations()
        noActions {   // no implicit slide: the buddy must never be seen travelling from the far left to where it was
            spriteLayer.position = CGPoint(x: sw / 2, y: sprite.size.height / 2)
            spriteLayer.transform = CATransform3DMakeScale(dir, 1, 1)
        }
        walk = nil
        guard dist > 1 else { return }

        let notch = notchSpan()
        var rx = resume?.x ?? 0
        if resume != nil, lastWalkSW > 0, abs(lastWalkSW - sw) > 0.5 { rx += (lastWalkSW - sw) / 2 }   // another animation's picture is wider or narrower: keep its CENTRE where the buddy stood, not its left edge
        lastWalkSW = sw
        var x0 = min(max(rx, 0), dist)
        if let n = notch, n.l - sw >= 0, n.r <= dist { x0 = portalSnap(x0, notch: n, sw: sw) }   // never start inside the notch
        if claude == .waiting || standsForMood {   // Claude needs you (or a result is being shown): stop right here
            let cx = x0 + sw / 2, face = ((resume?.right ?? true) ? 1 : -1) * dir
            noActions {
                spriteLayer.position = CGPoint(x: cx, y: sprite.size.height / 2)
                spriteLayer.transform = CATransform3DMakeScale(face, 1, 1)
            }
            holdPoint = (x0, resume?.right ?? true)
            walk = nil
            placeShadow(sw: sw, follow: nil, staticX: cx)
            if claude == .waiting { addClaude(Track(xs: [cx, cx], times: [0, 1], period: 1, once: false, flipV: [face, face], flipKeys: [0, 1])) }
            return
        }
        var legs = tuck ?? legs(from: x0, right: resume?.right ?? true, dist: dist, stroll: once)
        if tuck == nil, let n = notch { legs = portalize(legs, notch: n, sw: sw, dist: dist) }
        seekDwell = 0
        armSeek()
        if let i = legs.firstIndex(where: { $0.kind == .jump && $0.dur > 0 }) {   // someone is hiding: put the walk back to normal once it is over
            let over = legs[...i].reduce(0) { $0 + $1.dur } + 1.0
            let wid = walkID
            DispatchQueue.main.asyncAfter(owner: "Walker:394", deadline: .now() + over) { [weak self] in
                guard let self, self.walkID == wid, self.walk != nil else { return }
                self.currentWidth = -1; self.lastFrame = .null; self.layout()
            }
        }
        let period = legs.reduce(0) { $0 + $1.dur }
        guard let firstMove = legs.first(where: { $0.to != $0.from }), period > 0 else { return }

        var times: [Double] = [0], xs: [CGFloat] = [legs[0].from + sw / 2]
        var t = 0.0
        for l in legs { t += l.dur; times.append(t); xs.append(l.to + sw / 2) }

        // Facing follows the heading; a quick squash-turn (0.12 s) wherever it reverses (mid-pause if there is one).
        func facing(_ l: Leg) -> CGFloat { (l.to > l.from ? 1 : -1) * dir }
        let first = facing(firstMove)
        var flipT: [Double] = [0], flipV: [CGFloat] = [first]
        var prev: (leg: Leg, end: Double)?
        t = 0
        for l in legs {
            let start = t; t += l.dur
            guard l.to != l.from else { continue }
            if let p = prev, facing(p.leg) != facing(l) {
                let c = (p.end + start) / 2
                flipT += [c - 0.06, c + 0.06]; flipV += [facing(p.leg), facing(l)]
            }
            prev = (l, t)
        }
        if let p = prev, facing(p.leg) != first { flipT += [period - 0.12, period]; flipV += [facing(p.leg), first] }   // seam turn
        else { flipT.append(period); flipV.append(first) }
        var last = 0.0
        let flipKeys = flipT.map { v -> NSNumber in last = max(last, min(max(v, 0), period)); return NSNumber(value: last / period) }

        walk = WalkState(start: CACurrentMediaTime(), period: period, legs: legs, once: once)
        noActions {
            spriteLayer.position = CGPoint(x: xs[0], y: sprite.size.height / 2)
            spriteLayer.transform = CATransform3DMakeScale(first, 1, 1)
        }

        let move = CAKeyframeAnimation(keyPath: "position.x")
        move.values = xs
        move.keyTimes = times.map { NSNumber(value: $0 / period) }
        move.duration = period
        move.repeatCount = once ? 1 : .infinity
        let flip = CAKeyframeAnimation(keyPath: "transform.scale.x")
        flip.values = flipV
        flip.keyTimes = flipKeys
        flip.duration = period
        flip.repeatCount = once ? 1 : .infinity
        if once {   // hold the last pose until the completion below decides what comes next
            for a in [move, flip] { a.fillMode = .forwards; a.isRemovedOnCompletion = false }
        }
        if tuck == nil, let mix = idleMixAnimation(legs: legs, period: period, once: once) {   // the stops show the idle picture
            spriteLayer.removeAnimation(forKey: "frames")
            spriteLayer.add(mix, forKey: "frames")
            idleMix = true
        }
        let portals = portalAnimations(legs: legs, period: period, once: once, endHidden: tuck != nil)
        if let n = notch, !portals.isEmpty { addPortalRings(legs: legs, period: period, once: once, notch: n, sw: sw) }
        let track = Track(xs: xs, times: times, period: period, once: once, flipV: flipV, flipKeys: flipKeys)
        placeShadow(sw: sw, follow: track)
        if let fade = portals.first(where: { $0.0 == "portalFade" })?.1.copy() as? CAAnimation { shadowLayer?.add(fade, forKey: "portalFade") }   // the shadow goes in with the sprite
        addFeet(legs: legs, period: period, once: once, sw: sw, width: width, notch: notch)
        addPauseBubbles(legs: legs, track: track)
        addMusic(track: track)
        syncAmbient()
        addStayAwake(track)
        addClaude(track)
        addBuild(track)
        addFocus(track)
        txBegin()
        if once { CATransaction.setCompletionBlock { [weak self] in if let self, id == self.walkID { self.strollFinished() } } }
        spriteLayer.add(move, forKey: "walk")
        spriteLayer.add(flip, forKey: "flip")
        for (key, a) in portals { spriteLayer.add(a, forKey: key) }
        txCommit()
    }

    /// Where a bubble sits in the sprite layer's coordinates: top of what is visible (sprites taller than the bar are
    /// clipped at the screen top), tail over the middle, plus the user's nudge. Every bubble mirrors with the sprite (Flip Direction and each turn), about the sprite's vertical axis.
    private func bubbleSpot() -> CGPoint {
        CGPoint(x: spriteLayer.bounds.width / 2 + baseEffDX, y: bubbleBaseY + bubbleDY)   // (the layer's centre: it may be wider than the picture, see canvasWidth) mirrored with the sprite, offset included
    }

    /// The bubble's height in the stage coordinates of the art showing. It is anchored to the WALK (the walk's size and stand height), never to the art that
    /// is playing: the same screen position in every animation. Computed from the screen, not from `stageFrame`, which still holds the old art's rectangle
    /// while a swap is under way.
    private var bubbleBaseY: CGFloat {
        let screen = NSScreen.screens.first
        let screenTop = screen?.frame.maxY ?? stageFrame.maxY
        let curOffset = artOffset ?? spriteOffset
        let walkStageMinY = (screen?.visibleFrame.maxY ?? (stageFrame.minY - curOffset + 2)) - 2 + spriteOffset
        let walkTopVisible = screenTop - walkStageMinY
        let walkH = baseSprite?.size.height ?? spriteHeight
        return (spriteOffset - curOffset) + min(walkH, walkTopVisible) - 17
    }

    /// The bubble nudge changed (slider): move the live pause bubbles and flash a sample "!" on the sprite to check against.
    func bubblesMoved() {
        txBegin()
        CATransaction.setDisableActions(true)
        for b in pauseBubbles { b.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY) }
        musicBubble?.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        musicNotes?.position = CGPoint(x: effDX + (bubbleFlip ? -14 : 14), y: bubbleBaseY + bubbleDY + 4)
        claudeBubble?.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        buildBubble?.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        txCommit()
        showSample()
    }

    /// A speech bubble: holder (positioned, mirrors with the sprite) > inner (pops / pulses about the tail) > frame + glyph.
    /// The frame mirrors with everything else, so the tail swaps sides when the sprite is flipped; the glyph (text, emoji,
    /// notes) is counter-flipped about its own centre (`keepUpright`), so it always faces forward.
    private struct Bub { let holder: CALayer; let inner: CALayer; let frame: CALayer; let glyph: CALayer }

    private func makeBubble(_ art: BubbleArt?) -> Bub {
        #if SELFTEST
        WWLog.write("bubbleAdd", "tag=\(art?.tag ?? "-")")
        #endif
        let holder = CALayer()
        holder.bounds = .zero
        holder.anchorPoint = .zero
        let inner = CALayer()
        let sc = bubbleScale
        inner.bounds = CGRect(x: 0, y: 0, width: 16 * sc, height: 16 * sc)   // 1 pt per bubble pixel at the default size: crisp at 2x
        inner.anchorPoint = CGPoint(x: bubbleFlip ? 0.6 : 0.4, y: 0)   // grows out of the tail
        inner.position = .zero
        let frame = CALayer()
        frame.bounds = inner.bounds
        frame.anchorPoint = .zero
        frame.position = .zero
        if bubbleFlip { frame.anchorPoint = CGPoint(x: 0.5, y: 0.5); frame.position = CGPoint(x: 8 * sc, y: 8 * sc); frame.transform = CATransform3DMakeScale(-1, 1, 1) }
        let glyph = CALayer()
        glyph.bounds = inner.bounds
        glyph.anchorPoint = CGPoint(x: 0.5, y: 0.5)                 // flips about the middle of the frame
        glyph.position = CGPoint(x: 8 * sc, y: 8 * sc)
        frame.contents = art?.frame
        glyph.contents = art?.glyph
        for l in [frame, glyph] { l.magnificationFilter = .nearest; l.minificationFilter = .nearest; l.actions = ["contents": NSNull()] }   // a swapped icon never cross-fades through the old one
        inner.addSublayer(frame)
        inner.addSublayer(glyph)
        holder.addSublayer(inner)
        return Bub(holder: holder, inner: inner, frame: frame, glyph: glyph)
    }

    private func glyphOf(_ holder: CALayer) -> CALayer? { holder.sublayers?.first?.sublayers?.last }

    /// The bubble's glyph is never mirrored (it must not read backwards): the same flip timeline as the axis layer's cancels the
    /// axis's mirroring of it, while the frame keeps the mirroring (the tail swaps sides).
    private func keepUpright(_ b: CALayer, _ t: Track) {
        b.transform = CATransform3DMakeScale(t.flipV[0], 1, 1)
        let a = CAKeyframeAnimation(keyPath: "transform.scale.x")
        a.values = t.flipV
        a.keyTimes = t.flipKeys
        a.duration = t.period
        a.repeatCount = t.once ? 1 : .infinity
        if t.once { a.fillMode = .forwards; a.isRemovedOnCompletion = false }
        b.add(a, forKey: "upright")
    }

    /// Which way the sprite is mirrored right now (-1 mirrored, 1 not). Bubbles that are sprite children counter it once.
    private func facingSign() -> CGFloat {
        (spriteLayer.presentation()?.transform.m11 ?? spriteLayer.transform.m11) < 0 ? -1 : 1
    }

    private func showSample() {
        guard window.isVisible, !asleep, !transitioning, !musicOn, claude == .none, !focusOn, let art = Bubble.exclaimArt else { return }   // while music plays its own bubble moves live instead
        sampleToken += 1
        let token = sampleToken
        let b: CALayer
        if let s = sample, s.superlayer != nil { b = s } else {
            b = makeBubble(art).holder
            spriteLayer.addSublayer(b)
            sample = b
        }
        txBegin()
        CATransaction.setDisableActions(true)
        b.position = bubbleSpot()
        glyphOf(b)?.transform = CATransform3DMakeScale(facingSign(), 1, 1)   // the glyph faces forward whichever way the sprite faces
        b.opacity = 0
        txCommit()
        let life = CAKeyframeAnimation(keyPath: "opacity")   // stays up while the slider moves, fades ~2 s after the last step
        life.values = [1, 1, 0]
        life.keyTimes = [0, 0.8, 1]
        life.duration = 2.5
        b.removeAnimation(forKey: "life")
        txBegin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, token == self.sampleToken else { return }
            b.removeFromSuperlayer()
            self.sample = nil
        }
        b.add(life, forKey: "life")
        txCommit()
    }

    /// The walk's x as an additive animation, so a layer that is not a child of the sprite can ride along with it.
    private func followAnimation(xs: [CGFloat], times: [Double], period: Double, once: Bool) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: "position.x")
        a.values = xs
        a.isAdditive = true
        a.keyTimes = times.map { NSNumber(value: $0 / period) }
        a.duration = period
        a.repeatCount = once ? 1 : .infinity
        if once { a.fillMode = .forwards; a.isRemovedOnCompletion = false }
        return a
    }

    /// The layer the walk-following bubbles hang from: it rides the sprite's x and has the sprite's own flip timeline, so
    /// anything placed on it mirrors with the sprite (tail, glyph and offset) instead of staying fixed.
    private func axis(_ t: Track) -> CALayer? {
        if let a = axisLayer { return a }
        guard let host = stageLayer else { return nil }
        let a = CALayer()
        a.anchorPoint = .zero
        a.bounds = .zero
        a.position = .zero
        a.transform = CATransform3DMakeScale(t.flipV[0], 1, 1)
        a.add(followAnimation(xs: t.xs, times: t.times, period: t.period, once: t.once), forKey: "follow")
        let flip = CAKeyframeAnimation(keyPath: "transform.scale.x")
        flip.values = t.flipV
        flip.keyTimes = t.flipKeys
        flip.duration = t.period
        flip.repeatCount = t.once ? 1 : .infinity
        if t.once { flip.fillMode = .forwards; flip.isRemovedOnCompletion = false }
        a.add(flip, forKey: "flip")
        host.addSublayer(a)
        axisLayer = a
        return a
    }

    private func clearAxis() {
        axisLayer?.removeFromSuperlayer()
        axisLayer = nil
    }

    // MARK: Claude Code

    /// Claude Code's state, from the hooks (see AppDelegate). Rebuilds the walk so the speed, stillness and bubble follow.
    func setClaude(_ mood: ClaudeMood, tool: ClaudeTool? = nil) {
        guard mood != claude || mood == .done else { if mood == .working { setClaudeTool(tool) }; return }   // a new "done" replays the cheer
        claude = mood
        doneJumped = false
        claudeDoneAt = nil
        claudeDoneToken += 1
        if mood == .done {   // the "done" display ends by its own one-shot timer (5 s), never by an animation's completion: a rebuilt walk or a lost completion must not leave it up
            let tok = claudeDoneToken
            DispatchQueue.main.asyncAfter(owner: "Walker:640", deadline: .now() + Walker.claudeDoneSeconds) { [weak self] in
                guard let self, tok == self.claudeDoneToken, self.claude == .done else { return }
                self.onClaudeDone?()
            }
        }
        claudeTool = mood == .working ? tool : nil
        if mood == .waiting { announce("claude.waiting", .normal, after: 0) } else if mood == .done { announce("claude.done", .normal, after: 0) }
        restartWalk()
        syncPack()
    }

    /// The tool Claude is using changed while it keeps working: swap the bubble's icon in place (no walk rebuild).
    func setClaudeTool(_ tool: ClaudeTool?) {
        guard claude == .working, tool != claudeTool else { return }
        claudeTool = tool
        guard let b = claudeBubble, let glyph = glyphOf(b), let arts = workArts() else { return }
        glyph.contents = arts.a.glyph
        glyph.removeAnimation(forKey: "pulse")
        glyph.add(workPulse(arts.a, arts.b), forKey: "pulse")
    }

    /// The two frames of the working bubble: the plain spark, or the spark with the current tool's icon.
    private func workArts() -> (a: BubbleArt, b: BubbleArt)? {
        if let t = claudeTool, let a = Bubble.claudeTool(t, 0), let b = Bubble.claudeTool(t, 1) { return (a, b) }
        guard let a = Bubble.claudeWorkAArt, let b = Bubble.claudeWorkBArt else { return nil }
        return (a, b)
    }

    private func workPulse(_ a: BubbleArt, _ b: BubbleArt) -> CAKeyframeAnimation {
        let pulse = CAKeyframeAnimation(keyPath: "contents")
        pulse.values = [a.glyph, b.glyph]; pulse.calculationMode = .discrete; pulse.duration = 0.9; pulse.repeatCount = .infinity
        return pulse
    }

    private func clearClaude() {
        dropSwap(claudeBubble); claudeBubble?.removeFromSuperlayer(); claudeBubble = nil
        for k in ["attention", "cheer"] { spriteLayer.removeAnimation(forKey: k) }
    }

    /// The four things that hold the bubble slot, highest first by default; the user can reorder them (Settings > chat symbols > Edit priority).
    enum Reaction: String, CaseIterable { case claude, build, focus, music }
    static let defaultPriority: [Reaction] = [.claude, .build, .focus, .music]
    static func savedPriority() -> [Reaction] {
        let saved = (UserDefaults.standard.stringArray(forKey: "reactionPriority") ?? []).compactMap(Reaction.init(rawValue:))
        return Set(saved).count == Reaction.allCases.count && saved.count == Reaction.allCases.count ? saved : defaultPriority
    }
    private func isActive(_ r: Reaction) -> Bool {
        switch r { case .claude: return claude != .none; case .build: return buildTool != nil; case .focus: return focusOn; case .music: return musicOn }
    }
    /// Something the user ranks higher is going on, so this one stays out of the bubble slot.
    private func blocked(_ r: Reaction) -> Bool {
        let order = Self.savedPriority()
        guard let i = order.firstIndex(of: r) else { return false }
        return order[..<i].contains { isActive($0) }
    }

    /// The Claude bubble over the sprite's head (pixel spark): pulsing while it works, spark + "?" while it waits for you
    /// (the sprite stands still and hops for attention), spark + check for a few seconds when it is done (with a cheer).
    private func addClaude(_ t: Track) {
        guard claude != .none, !blocked(.claude), let parent = axis(t) else { return }
        let bub = makeBubble(nil)
        let b = bub.holder, inner = bub.inner
        b.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        func show(_ art: BubbleArt?) { bub.frame.contents = art?.frame; bub.glyph.contents = art?.glyph }
        switch claude {
        case .working:
            guard let arts = workArts() else { return }
            show(arts.a)
            bub.glyph.add(workPulse(arts.a, arts.b), forKey: "pulse")
        case .waiting:
            show(Bubble.claudeAskArt)
            let beat = CAKeyframeAnimation(keyPath: "transform.scale")
            beat.values = [1, 1.18, 1]; beat.duration = 0.7; beat.repeatCount = .infinity
            inner.add(beat, forKey: "beat")
            if !reduceMotion {   // waiting keeps its own small bounce: the pack's Hop is for things that worked
                let hop = CAKeyframeAnimation(keyPath: "position.y")
                hop.values = [0, 7, 0, 0]; hop.keyTimes = [0, 0.15, 0.3, 1]; hop.isAdditive = true
                hop.duration = 1.4; hop.repeatCount = .infinity
                spriteLayer.add(hop, forKey: "attention")
            }
        case .done:
            show(Bubble.claudeDoneArt)
            if !reduceMotion, !doneJumped {   // the jump plays once per finish: a rebuilt walk (the gesture swaps art) must not start it again
                doneJumped = true
                if !gesture(["Roar", "Attack", "Strike", "Hop"], times: 1, event: "done") {   // a roar or attack first, else the pack's Hop, else a made-up jump
                    let cheer = CAKeyframeAnimation(keyPath: "position.y")
                    cheer.values = [0, 8, 0]; cheer.isAdditive = true; cheer.duration = 0.4; cheer.repeatCount = 1
                    spriteLayer.add(cheer, forKey: "cheer")
                }
            }
            let life = CAKeyframeAnimation(keyPath: "opacity")
            life.values = [0, 1, 1, 0]; life.keyTimes = [0, 0.04, 0.88, 1]; life.duration = Walker.claudeDoneSeconds
            // A rebuilt walk (the gesture swaps art) must not blink the bubble out and fade it in again: carry on from where its 8 s had got to.
            let now = CACurrentMediaTime()
            if claudeDoneAt == nil { claudeDoneAt = now }
            life.timeOffset = min(max(now - (claudeDoneAt ?? now), 0), Walker.claudeDoneSeconds - 0.01)
            b.opacity = 0
            b.add(life, forKey: "life")
        case .none: return
        }
        keepUpright(bub.glyph, t)
        parent.addSublayer(b)
        claudeBubble = b
    }

    // MARK: Progress trail

    /// One line of the trail along the bar: a build or a task. `progress` nil means "working, no percentage" (a sweeping shimmer).
    struct TrailLane: Equatable { var id: String; var color: NSColor; var progress: Double? }
    private var trailLanes: [TrailLane] = []
    private var trailLayers: [String: (box: CALayer, fill: CALayer)] = [:]
    var trailCount: Int { trailLanes.count }

    /// Shows these lanes (up to three, stacked from the bar's edge up) and removes the others. Lanes are thin Core Animation layers behind
    /// the sprite; the fill grows with the progress and an unknown one sweeps. Nothing runs in the app between updates.
    func setTrails(_ lanes: [TrailLane]) {
        trailLanes = lanes
        syncTrails(animated: true)
    }

    private func syncTrails(animated: Bool) {
        guard let host = stageLayer else { return }
        let width = max(stageFrame.width, 1), h: CGFloat = 3
        txBegin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.35)
        let keep = Set(trailLanes.map(\.id))
        for (id, l) in trailLayers where !keep.contains(id) {
            trailLayers[id] = nil
            l.box.opacity = 0   // fades (implicit animation), then goes
            DispatchQueue.main.asyncAfter(owner: "Walker:770", deadline: .now() + 0.5) { l.box.removeFromSuperlayer() }
        }
        for (i, lane) in trailLanes.enumerated() {
            let pair: (box: CALayer, fill: CALayer)
            if let p = trailLayers[lane.id] { pair = p } else {
                let box = CALayer(), fill = CALayer()
                box.anchorPoint = .zero; fill.anchorPoint = .zero
                box.masksToBounds = true; box.cornerRadius = h / 2
                box.zPosition = -1   // behind the sprite
                box.addSublayer(fill)
                host.addSublayer(box)
                pair = (box, fill)
                trailLayers[lane.id] = pair
            }
            pair.box.frame = CGRect(x: 0, y: CGFloat(i) * (h + 1), width: width, height: h)
            pair.box.backgroundColor = lane.color.withAlphaComponent(0.22).cgColor
            pair.fill.backgroundColor = lane.color.cgColor
            if let p = lane.progress {
                pair.fill.removeAnimation(forKey: "sweep")
                pair.fill.frame = CGRect(x: 0, y: 0, width: width * CGFloat(min(max(p, 0), 1)), height: h)
            } else {
                pair.fill.frame = CGRect(x: 0, y: 0, width: 160, height: h)
                if pair.fill.animation(forKey: "sweep") == nil && !reduceMotion {
                    let sweep = CABasicAnimation(keyPath: "position.x")
                    sweep.fromValue = -160; sweep.toValue = width; sweep.duration = max(width / 700, 1); sweep.repeatCount = .infinity
                    pair.fill.add(sweep, forKey: "sweep")
                }
            }
        }
        txCommit()
    }

    // MARK: Notch portal

    /// Walk through the notch like a portal instead of behind it (user setting; only on a Mac with a notch).
    var notchPortal = true
    private var portalRings: [CALayer] = []

    /// The primary screen's notch as left / right x in window coordinates, or nil (no notch, or the setting is off).
    /// Where the portals sit: the hardware notch, moved sideways by `notchShift` and widened by `notchPad` on each side.
    func notchSpan() -> (l: CGFloat, r: CGFloat)? {
        guard notchPortal, let n = Walker.hardwareNotch() else { return nil }
        guard !notchUseDefault else { return n }   // the default notch: the saved position / width stay, but are not applied
        let l = n.l - notchPad + notchShift, r = n.r + notchPad + notchShift
        return r - l >= 40 ? (l, r) : (l, l + 40)
    }
    var notchShift: CGFloat = 0   // points the portals are nudged left (-) / right (+)
    var notchUseDefault = false   // snap back to the real notch (no offset, default width) without losing the sliders' values
    var notchPad: CGFloat = 0     // points added (or removed, if negative) on each side of the notch

    private var guideLayer: CALayer?
    #if SELFTEST
    var selfTestGuideLayers: Int { guideLayer?.sublayers?.count ?? 0 }
    #endif
    private var guideToken = 0

    /// A glowing notch-shaped outline where the portals are (and a faint one on the real notch) while the notch sliders move; they fade
    /// out about 2 s after the last step. One-shot animation, nothing runs afterwards.
    func showNotchGuide() {
        guard let host = stageLayer, let n = notchSpan(), let hw = Walker.hardwareNotch() else { return }
        guideToken += 1
        let token = guideToken
        let screen = NSScreen.screens.first
        let top = (screen?.frame.maxY ?? stageFrame.maxY) - stageFrame.minY   // the screen's top edge in this window
        let depth = min(max(screen?.safeAreaInsets.top ?? 0, 32), top)             // how far the notch hangs down
        let glow = CGColor(red: 0.45, green: 0.88, blue: 1, alpha: 1)
        /// The notch's outline: hangs from the top edge, rounded bottom corners, small flares where it meets the screen edge.
        func notchShape(_ l: CGFloat, _ r: CGFloat) -> CGPath {
            let rb: CGFloat = 10, fl: CGFloat = 6, bottom = top - depth
            let p = CGMutablePath()
            p.move(to: CGPoint(x: l - fl, y: top))
            p.addQuadCurve(to: CGPoint(x: l, y: top - fl), control: CGPoint(x: l, y: top))
            p.addLine(to: CGPoint(x: l, y: bottom + rb))
            p.addQuadCurve(to: CGPoint(x: l + rb, y: bottom), control: CGPoint(x: l, y: bottom))
            p.addLine(to: CGPoint(x: r - rb, y: bottom))
            p.addQuadCurve(to: CGPoint(x: r, y: bottom + rb), control: CGPoint(x: r, y: bottom))
            p.addLine(to: CGPoint(x: r, y: top - fl))
            p.addQuadCurve(to: CGPoint(x: r + fl, y: top), control: CGPoint(x: r, y: top))
            return p
        }
        func outline(_ l: CGFloat, _ r: CGFloat, stroke: CGColor, width: CGFloat, fill: CGColor?, glowing: Bool) -> CAShapeLayer {
            let sh = CAShapeLayer()
            sh.path = notchShape(l, r)
            sh.fillColor = fill
            sh.strokeColor = stroke
            sh.lineWidth = width
            sh.lineJoin = .round
            if glowing { sh.shadowColor = glow; sh.shadowOpacity = 1; sh.shadowRadius = 6; sh.shadowOffset = .zero }
            return sh
        }
        guideLayer?.removeFromSuperlayer()
        let g = CALayer()
        g.frame = host.bounds
        g.addSublayer(outline(hw.l, hw.r, stroke: CGColor(gray: 1, alpha: 0.4), width: 1, fill: nil, glowing: false))                 // the real notch
        g.addSublayer(outline(n.l, n.r, stroke: glow, width: 2, fill: CGColor(red: 0.45, green: 0.88, blue: 1, alpha: 0.18), glowing: true))   // the portals' notch
        g.opacity = 0
        host.addSublayer(g)
        guideLayer = g
        let life = CAKeyframeAnimation(keyPath: "opacity")
        life.values = [1, 1, 0]
        life.keyTimes = [0, 0.8, 1]
        life.duration = 2.5
        txBegin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, token == self.guideToken else { return }
            g.removeFromSuperlayer()
            self.guideLayer = nil
        }
        g.add(life, forKey: "life")
        txCommit()
    }

    /// The physical notch. macOS reports the usable areas left and right of it, so the notch is what lies between them. If a notched
    /// Mac reports no areas, a MacBook Air 13" notch (179 pt wide, centred) is assumed.
    static func hardwareNotch() -> (l: CGFloat, r: CGFloat)? {
        guard let screen = NSScreen.screens.first else { return nil }
        #if SELFTEST
        if let f = ProcessInfo.processInfo.environment["WW_FAKE_NOTCH"]?.split(separator: ",").compactMap({ Double($0) }), f.count == 2 { return (CGFloat(f[0]), CGFloat(f[1])) }
        #endif
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, r.minX > l.maxX { return (l.maxX - screen.frame.minX, r.minX - screen.frame.minX) }
        guard screen.safeAreaInsets.top > 0 else { return nil }
        let mid = screen.frame.width / 2
        return (mid - 89.5, mid + 89.5)
    }

    /// A sprite's left edge that would overlap the notch moves to the nearer side of it.
    private func portalSnap(_ x: CGFloat, notch n: (l: CGFloat, r: CGFloat), sw: CGFloat) -> CGFloat {
        let a = n.l - sw, b = n.r
        return x > a && x < b ? (x - a < b - x ? a : b) : x
    }

    /// Splits every leg that crosses the notch into: walk to its edge, hop in (slides half a sprite into the notch, which the hardware
    /// hides, while shrinking), an instant jump, pop out of the far side, walk on. Pauses inside the notch move to its edge.
    // Hide and seek: now and then (a few minutes apart, only on a Mac with a notch) one trip through the notch stays out of sight for a few
    // seconds before the buddy pops out the far side. The dwell is a hidden zero-distance leg; once it is over the walk is rebuilt without it.
    private var seekDwell: Double = 0
    private var seekTimer: DispatchSourceTimer?
    private func hiding(at x: CGFloat) -> [Leg] {
        guard seekDwell > 0 else { return [] }
        defer { seekDwell = 0 }
        return [Leg(dur: seekDwell, from: x, to: x, kind: .jump)]
    }
    /// One random wait of 4 to 12 minutes, re-armed each time; nothing runs in between.
    func armSeek() {
        guard seekTimer == nil, Walker.hardwareNotch() != nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + Double.random(in: 240...720))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.seekTimer?.cancel(); self.seekTimer = nil
            let calm = self.window.isVisible && !self.asleep && !self.transitioning && !self.suppressed && self.claude == .none && !self.focusOn
                && self.buildTool == nil && !self.musicOn && !self.reduceMotion && self.walk != nil && self.notchSpan() != nil
            if calm { self.seekDwell = Double.random(in: 3.5...6); self.currentWidth = -1; self.lastFrame = .null; self.layout() }
            self.armSeek()
        }
        t.resume()
        seekTimer = t
    }
    private func portalize(_ legs: [Leg], notch n: (l: CGFloat, r: CGFloat), sw: CGFloat, dist: CGFloat) -> [Leg] {
        let a = n.l - sw, b = n.r            // left-edge x where the sprite touches the notch on its left / sits just right of it
        guard a >= 0, b <= dist else { return legs }
        let slide = sw * 0.5, hop = 0.22
        var out: [Leg] = []
        for l in legs {
            let f = portalSnap(l.from, notch: n, sw: sw), t = portalSnap(l.to, notch: n, sw: sw)
            if l.from == l.to { out.append(Leg(dur: l.dur, from: f, to: f)); continue }   // a pause
            let rate = l.dur / Double(abs(l.to - l.from))
            if f <= a, t >= b {   // heading right through it
                if a - f > 0.5 { out.append(Leg(dur: Double(a - f) * rate, from: f, to: a)) }
                out += [Leg(dur: hop, from: a, to: a + slide, kind: .portalIn), Leg(dur: 0, from: a + slide, to: b - slide, kind: .jump)] + hiding(at: b - slide) + [Leg(dur: hop, from: b - slide, to: b, kind: .portalOut)]
                if t - b > 0.5 { out.append(Leg(dur: Double(t - b) * rate, from: b, to: t)) }
            } else if f >= b, t <= a {   // heading left through it
                if f - b > 0.5 { out.append(Leg(dur: Double(f - b) * rate, from: f, to: b)) }
                out += [Leg(dur: hop, from: b, to: b - slide, kind: .portalIn), Leg(dur: 0, from: b - slide, to: a + slide, kind: .jump)] + hiding(at: a + slide) + [Leg(dur: hop, from: a + slide, to: a, kind: .portalOut)]
                if a - t > 0.5 { out.append(Leg(dur: Double(a - t) * rate, from: a, to: t)) }
            } else if abs(t - f) > 0.5 {
                out.append(Leg(dur: Double(abs(t - f)) * rate, from: f, to: t))
            }
        }
        return out
    }

    /// The sprite's own part of a portal trip, as animations on the walk's timeline: it fades into the notch, hops, and
    /// fades back in on the other side. Render-server only.
    private func portalAnimations(legs: [Leg], period: Double, once: Bool, endHidden: Bool = false) -> [(String, CAAnimation)] {
        guard legs.contains(where: { $0.kind == .jump || $0.kind == .portalIn }) else { return [] }
        var pts: [(t: Double, vis: CGFloat, hop: CGFloat)] = [(0, 1, 0)]
        var t = 0.0
        for l in legs {
            let s = t; t += l.dur
            switch l.kind {
            case .portalIn: pts += [(s, 1, 0), (s + l.dur * 0.5, 0.6, 9), (t, 0, 2)]
            case .jump: pts += [(s, 0, 2), (t, 0, 2)]
            case .portalOut: pts += [(s, 0, 2), (s + l.dur * 0.5, 0.6, 9), (t, 1, 0)]
            case .move: break
            }
        }
        if !endHidden { pts.append((period, 1, 0)) }   // a loop closes where it began; a walk into the notch's bed ends out of sight
        func animation(_ keyPath: String, _ values: [CGFloat], additive: Bool = false) -> CAKeyframeAnimation {
            let a = CAKeyframeAnimation(keyPath: keyPath)
            a.values = values
            a.keyTimes = pts.map { NSNumber(value: min(max($0.t / period, 0), 1)) }
            a.duration = period
            a.isAdditive = additive
            a.repeatCount = once ? 1 : .infinity
            if once { a.fillMode = .forwards; a.isRemovedOnCompletion = false }
            return a
        }
        // Only opacity and position: never animate `transform.scale.y` here. The flip is a negative x scale, and animating one scale axis
        // of such a transform makes Core Animation re-compose it as a 180 degree turn, which left the sprite upside down.
        return [("portalFade", animation("opacity", pts.map(\.vis))),
                ("portalHop", animation("position.y", pts.map(\.hop), additive: true))]
    }

    /// An ultra-wormhole portal (white core, blue halo, flickering lightning) at each edge of the notch, lit while the sprite goes in or comes out there.
    private func addPortalRings(legs: [Leg], period: Double, once: Bool, notch n: (l: CGFloat, r: CGFloat), sw: CGFloat) {
        guard let host = stageLayer else { return }
        var spans: [[(Double, Double)]] = [[], []]   // [left edge, right edge]
        var t = 0.0
        for l in legs {
            let s = t; t += l.dur
            guard l.kind == .portalIn || l.kind == .portalOut else { continue }
            spans[(l.from + sw / 2) < (n.l + n.r) / 2 ? 0 : 1].append((s, t))
        }
        let h = min(max(sprite.size.height, 20), 30)
        for (side, list) in spans.enumerated() where !list.isEmpty {
            let ring = CAShapeLayer()
            let rect = CGRect(x: -6, y: -h / 2, width: 12, height: h)
            ring.path = CGPath(ellipseIn: rect, transform: nil)
            ring.fillColor = CGColor(red: 0.4, green: 0.2, blue: 0.9, alpha: 0.25)
            ring.strokeColor = CGColor(red: 0.45, green: 0.88, blue: 1, alpha: 1)
            ring.lineWidth = 2
            ring.shadowColor = CGColor(red: 0.45, green: 0.88, blue: 1, alpha: 1)
            ring.shadowOpacity = 0.9; ring.shadowRadius = 4; ring.shadowOffset = .zero
            ring.position = CGPoint(x: side == 0 ? n.l - 1 : n.r + 1, y: sprite.size.height / 2)
            ring.opacity = 0
            let swirl = CAShapeLayer()   // a dashed inner ring that keeps turning
            swirl.path = CGPath(ellipseIn: rect.insetBy(dx: 3, dy: 4), transform: nil)
            swirl.fillColor = nil
            swirl.strokeColor = CGColor(red: 0.85, green: 0.6, blue: 1, alpha: 0.95)
            swirl.lineWidth = 1.5
            swirl.lineDashPattern = [3, 3]
            let spin = CABasicAnimation(keyPath: "lineDashPhase"); spin.fromValue = 0; spin.toValue = -12; spin.duration = 0.6; spin.repeatCount = .infinity
            swirl.add(spin, forKey: "spin")
            ring.addSublayer(swirl)
            var ts: [Double] = [0], vs: [Float] = [0]
            for (a, b) in list {
                let pre = max(a - 0.12, ts.last!), post = min(b + 0.25, period)
                ts += [pre, max(a, pre), max(b, a), max(post, b)]; vs += [0, 1, 1, 0]
            }
            ts.append(period); vs.append(0)
            let glow = CAKeyframeAnimation(keyPath: "opacity")
            glow.values = vs
            glow.keyTimes = ts.map { NSNumber(value: min(max($0 / period, 0), 1)) }
            glow.duration = period
            glow.repeatCount = once ? 1 : .infinity
            if once { glow.fillMode = .forwards; glow.isRemovedOnCompletion = false }
            ring.add(glow, forKey: "glow")
            host.addSublayer(ring)
            portalRings.append(ring)
        }
    }

    private func clearPortals() { portalRings.forEach { $0.removeFromSuperlayer() }; portalRings = [] }

    /// Every walk-related animation off the sprite (the walk, the flip and a portal trip).
    private func removeWalkAnimations() {
        for k in ["walk", "flip", "portalFade", "portalHop"] { spriteLayer.removeAnimation(forKey: k) }
        for k in ["follow", "portalFade"] { shadowLayer?.removeAnimation(forKey: k) }
        clearPortals()
        clearFeet()
    }

    // MARK: Ground shadow and footprints (render-server animations; nothing runs in this process)

    /// Where the sun is: a long shadow leaning away from it in the morning and the evening, short at noon, faint at night.
    private func sunShadow(width sw: CGFloat, hour: Double? = nil) -> (width: CGFloat, shift: CGFloat, alpha: CGFloat) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let h = hour ?? (Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60)
        guard h >= 6, h <= 18 else { return (sw * 0.7, 0, 0.12) }
        let f = (h - 6) / 12, up = sin(f * .pi)               // 0 at sunrise and sunset, 1 at noon
        let low = CGFloat(1 - up)
        return (sw * 0.7 * (1 + low * 1.2), (f < 0.5 ? 1 : -1) * low * sw * 0.4, CGFloat(0.16 + 0.14 * up))
    }

    /// The shadow under the sprite. With `follow` it rides the walk's x (an additive animation, like the bubbles); without, it sits at `staticX`.
    private func placeShadow(sw: CGFloat, follow: Track?, staticX: CGFloat = 0) {
        guard groundShadow, let host = stageLayer else { shadowLayer?.opacity = 0; return }
        let s: CALayer
        if let have = shadowLayer { s = have } else {
            s = CALayer()
            s.actions = Walker.noImplicit
            s.cornerRadius = 2
            host.insertSublayer(s, below: spriteLayer)
            shadowLayer = s
        }
        let sun = sunShadow(width: sw)
        for k in ["follow", "portalFade"] { s.removeAnimation(forKey: k) }
        txBegin()
        CATransaction.setDisableActions(true)
        s.bounds = CGRect(x: 0, y: 0, width: sun.width, height: 4)
        s.backgroundColor = CGColor(gray: 0, alpha: sun.alpha)
        s.opacity = 1
        s.position = CGPoint(x: (follow == nil ? staticX : 0) + sun.shift, y: 1)
        txCommit()
        if let t = follow { s.add(followAnimation(xs: t.xs, times: t.times, period: t.period, once: t.once), forKey: "follow") }
    }

    private func clearFeet() {
        footBox?.removeFromSuperlayer()
        footBox = nil
        footCount = 0
    }

    /// Little prints under the feet: one tiny layer per spot along the bar, each with its own opacity keyframes on the walk's loop
    /// (it lights when the sprite passes and fades a few seconds later). A spot the sprite crosses again within the fade is skipped.
    private func addFeet(legs: [Leg], period: Double, once: Bool, sw: CGFloat, width: CGFloat, notch: (l: CGFloat, r: CGFloat)?) {
        guard footprints, !reduceMotion, period > 0, let host = stageLayer else { return }
        let step = max(14, width / 110)
        let fade = 2.6
        let box = CALayer()
        var count = 0
        var x = step / 2
        while x < width {
            let spot = x
            x += step
            if let n = notch, spot > n.l - 2, spot < n.r + 2 { continue }
            var hits: [Double] = []
            var t = 0.0
            for l in legs {
                if l.kind == .move, l.to != l.from, l.dur > 0 {
                    let a = l.from + sw / 2, b = l.to + sw / 2
                    if spot >= min(a, b), spot <= max(a, b) { hits.append(t + l.dur * Double((spot - a) / (b - a))) }
                }
                t += l.dur
            }
            var keys: [Double] = [0], values: [Float] = [0]
            var last = -fade
            for h in hits.sorted() where h - last >= fade && h < period {
                keys += [max(h - 0.001, keys.last!), h, min(h + fade, period)]
                values += [0, 0.7, 0]
                last = h
            }
            guard values.count > 1 else { continue }
            keys.append(period); values.append(0)
            let p = CALayer()
            p.bounds = CGRect(x: 0, y: 0, width: 3, height: 2)
            p.position = CGPoint(x: spot, y: count % 2 == 0 ? 1 : 3)   // left foot, right foot
            p.backgroundColor = CGColor(gray: 1, alpha: 1)
            p.borderColor = CGColor(gray: 0, alpha: 0.45)
            p.borderWidth = 0.5
            p.opacity = 0
            let a = CAKeyframeAnimation(keyPath: "opacity")
            a.values = values
            a.keyTimes = keys.map { NSNumber(value: min(max($0 / period, 0), 1)) }
            a.duration = period
            a.repeatCount = once ? 1 : .infinity
            p.add(a, forKey: "step")
            box.addSublayer(p)
            count += 1
        }
        guard count > 0 else { return }
        host.insertSublayer(box, below: spriteLayer)
        footBox = box
        footCount = count
    }

    // MARK: Sprite packs

    /// Loads a pack's art for a mood (at the current size); nil when the buddy is an ordinary sprite.
    var packLoader: ((PackState) -> Sprite?)?
    private var baseSprite: Sprite?
    private var packCacheKey = "walk"   // the animation the cached picture was loaded for (pain without art is the sad one)
    private var packCache: (state: PackState, sprite: Sprite)?   // the one non-walk picture kept in memory
#if SELFTEST
    private(set) var packState: PackState = .walk { didSet { WWLog.flag("packState", oldValue, packState) } }
#else
    private(set) var packState: PackState = .walk
#endif
#if SELFTEST
    private var transientPack: PackState? { didSet { WWLog.flag("transientPack", oldValue, transientPack) } }
#else
    private var transientPack: PackState?
#endif
    private var packArtShown = false   // the pack's own picture for `packState` is showing (not the walk picture standing in)
#if SELFTEST
    private var packHold: DispatchWorkItem? { didSet { WWLog.flag("packHold", oldValue, packHold) } }
#else
    private var packHold: DispatchWorkItem?
#endif

    /// Which mood the buddy is in right now: a brief reaction, else what Claude / a build / a Focus is doing, else walking.
    private func desiredPack(sleeping: Bool = false) -> PackState {
        // The buddy wears its walk art while it crosses the bar. The other art belongs to moments when it stands still: asleep,
        // waiting for you (idle), and the short stops for a result (cheer for a passed build, a finished task or the end of a
        // Focus, sad for a failure). Work and dance art are not shown: Claude working, builds and music keep it walking.
        if (sleeping || asleep) && !inBed { return .sleep }
        if claude == .waiting { return chosenState("waiting") ?? .idle }
        if let t = transientPack, t != .walk, t != .sleep { return t }
        return .walk
    }

    /// The buddy stops where it is for a mood whose own art is showing (cheer, sad); Claude waiting stops it too.
    private var standsForMood: Bool { packArtShown && transientPack != nil && packState == transientPack }

    /// True while the pack's own sleeping art is showing (the buddy sleeps upright in it): no turning onto its side, no dip.
    private var sleepsUpright: Bool { asleep && !inBed && packState == .sleep && packArtShown }

    /// Swaps to the pack's art for the current mood (does nothing without a pack, or when the art for that mood is missing).
    func syncPack(sleeping: Bool = false) {
        guard let loader = packLoader else { return }
        if baseSprite == nil { baseSprite = sprite }
        guard let base = baseSprite else { return }
        let want = desiredPack(sleeping: sleeping)
        guard want != packState else { return }
        let next: Sprite
        var shown = true
        var shownKey = want.rawValue   // the animation whose art is really shown: size and height are looked up under THIS key
        if want == .walk { next = base; shown = false }
        else if let c = packCache, c.state == want { next = c.sprite; shownKey = packCacheKey }
        else if let sp = loader(want) { packCache = (want, sp); packCacheKey = want.rawValue; next = sp; shownKey = want.rawValue }
        else if want == .pain, let sp = loader(.sad) { packCache = (want, sp); packCacheKey = PackState.sad.rawValue; next = sp; shownKey = PackState.sad.rawValue }   // no pain art: the hurt art stands in, at the hurt animation's own size and height
        else { next = base; shown = false }   // no art for this mood: keep the walk picture (and remember, so it is not looked for again)
        let wasShown = packArtShown
        packState = want
        onMoodChange?()
        packArtShown = shown
        if shown || wasShown {   // walk picture standing in for walk picture: nothing to swap
            swapArt(next, key: want == .walk || !shown ? "walk" : shownKey)
            if window.isVisible, !transitioning, !asleep { layout() }   // stop or start walking now, not at the next notification
        }
    }

    /// A brief mood (a cheer, a sad moment) for a few seconds, then back to what is going on. One-shot, no polling.
    func holdPack(_ state: PackState, for seconds: Double) {
        guard packLoader != nil else { return }
        var state = state
        let slot: String? = state == .cheer ? "success" : state == .sad ? "failure" : state == .pain ? "trouble" : nil
        if let slot, let k = eventChoice?(slot) {   // the user picked another animation for this kind of moment
            if k.hasPrefix("x:") { _ = gesture([String(k.dropFirst(2))]); return }
            if let st = PackState(rawValue: k) { state = st }
        }
        transientPack = state
        syncPack()
        packHold?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.transientPack = nil; self?.syncPack() }
        packHold = work
        DispatchQueue.main.asyncAfter(owner: "Walker:1217", deadline: .now() + seconds, execute: work)
    }

    // MARK: Ambient (Mac awareness)

    /// The Mac is hot / strained, or it is not any more: a pulsing glow around the sprite and a slower walk. `speed` multiplies with the battery's.
    func setAmbient(look: AmbientLook, speed: CGFloat) {
        guard look != ambientLook || speed != ambientSpeed else { return }
        ambientLook = look
        ambientSpeed = speed
        restartWalk()   // the walk is rebuilt, and `startWalk` re-applies the look
    }

    func clearAmbientLayer() {
        guard ambientGlow else { return }
        ambientGlow = false
        spriteLayer.removeAnimation(forKey: "strain")
        spriteLayer.shadowOpacity = 0
    }

    /// Stay awake: a lightning-bolt bubble over the head while the Mac is kept awake. The lowest persistent bubble: any ranked reaction (Claude, build, Focus, music) takes the slot.
    var stayAwakeLook = false { didSet { if stayAwakeLook != oldValue { restartWalk(); if window.isVisible, !transitioning, !asleep { layout() } } } }   // rebuild now (like Focus), not at the next notification
    private var awakeBubble: CALayer?
    private func addStayAwake(_ t: Track) {
        guard stayAwakeLook, !asleep, !Reaction.allCases.contains(where: { isActive($0) }), let parent = axis(t) else { return }
        let art = Bubble.boltArt
        let bub = makeBubble(art)
        bub.holder.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        keepUpright(bub.glyph, t)
        parent.addSublayer(bub.holder)
        awakeBubble = bub.holder
    }

    /// Hot: a pulsing red-orange glow around the sprite's shape; short on memory: a slower grey-blue one. One render-server animation.
    private func syncAmbient() {
        clearAmbientLayer()
        guard ambientLook != .none, !asleep, !reduceMotion else { return }
        let hot = ambientLook == .hot
        spriteLayer.shadowColor = hot ? CGColor(red: 1, green: 0.3, blue: 0.08, alpha: 1) : CGColor(red: 0.5, green: 0.62, blue: 0.82, alpha: 1)
        spriteLayer.shadowRadius = hot ? 4 : 3
        spriteLayer.shadowOffset = .zero
        spriteLayer.shadowOpacity = 0.25
        let pulse = CAKeyframeAnimation(keyPath: "shadowOpacity")
        pulse.values = hot ? [0.25, 1, 0.25] : [0.15, 0.7, 0.15]
        pulse.keyTimes = [0, 0.5, 1]
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        pulse.duration = hot ? 1.2 : 2.4   // heat pants faster than memory sighs
        pulse.repeatCount = .infinity
        spriteLayer.add(pulse, forKey: "strain")
        ambientGlow = true
    }

    // MARK: Build buddy

    /// A build started / finished: rebuild the walk so the hammer bubble follows (nil = none running).
    func setBuild(_ tool: BuildTool?) {
        guard tool != buildTool else { return }
        buildTool = tool
        restartWalk()
        syncPack()
    }

    private func clearBuild() { dropSwap(buildBubble); buildBubble?.removeFromSuperlayer(); buildBubble = nil }

    /// While a build runs: the tool's badge and a hammer that rises and falls (two frames), over the sprite's head.
    private func addBuild(_ t: Track) {
        guard let tool = buildTool, !blocked(.build), !asleep, let parent = axis(t),
              let a = Bubble.build(tool, .workA), let c = Bubble.build(tool, .workB) else { return }
        let bub = makeBubble(a)
        let b = bub.holder
        b.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        let hammer = CAKeyframeAnimation(keyPath: "contents")
        hammer.values = [a.glyph, c.glyph]; hammer.calculationMode = .discrete; hammer.duration = 0.7; hammer.repeatCount = .infinity
        bub.glyph.add(hammer, forKey: "hammer")
        keepUpright(bub.glyph, t)
        parent.addSublayer(b)
        buildBubble = b
    }

    /// A build finished: a pass cheers (three hops, the tool's badge and a green check), a failure shakes its head (the
    /// badge and a red cross). One-shot, so it shows over anything else, for a few seconds.
    func buildResult(_ tool: BuildTool, ok: Bool) { verdict(Bubble.build(tool, ok ? .pass : .fail), ok: ok) }

    /// Something finished: a success cheers (three hops, a green check), a failure shakes its head (a red cross). Shown over anything else.
    func verdict(_ art: BubbleArt?, ok: Bool, seconds: Double = 4, mood: PackState? = nil) {
        guard window.isVisible, !asleep, !transitioning else { return }
        if !reduceMotion {
            if ok {
                if packLoader?(.cheer) != nil { /* the pack's own cheer art plays (holdPack below) */ }
                else if !gesture(["Hop"], times: 1) {   // else its Hop, else a made-up jump
                    let cheer = CAKeyframeAnimation(keyPath: "position.y")
                    cheer.values = [0, 8, 0]; cheer.isAdditive = true; cheer.duration = 0.4; cheer.repeatCount = 3
                    spriteLayer.add(cheer, forKey: "cheer")
                }
            } else if packLoader != nil, packLoader?(.sad) != nil {
                // the pack's own hurt art plays (holdPack below): no made-up head shake on top of it
            } else {
                let shake = CAKeyframeAnimation(keyPath: "position.x")
                shake.values = [0, -3, 3, -3, 3, 0]; shake.isAdditive = true; shake.duration = 0.5
                spriteLayer.add(shake, forKey: "shake")
            }
        }
        announce(art?.tag, .normal, after: 0)
        puffBadge(art, duration: seconds)
        holdPack(mood ?? (ok ? .cheer : .sad), for: seconds)
    }

    /// A short stop in one of the pack's feelings (hurt, pain, cheer) for something that happened to the Mac. Does nothing for a buddy without
    /// that art (it keeps walking), while asleep, or while Claude has the buddy's attention.
    func react(_ mood: PackState, seconds: Double = 3) {
        guard window.isVisible, !asleep, !transitioning, claude == .none, packLoader != nil, !gameHolding else { return }
        holdPack(mood, for: seconds)
    }

    // MARK: Focus timer

    /// Focus started / ended: rebuild the walk so the speed, steadiness and hourglass follow.
    func setFocus(_ on: Bool) {
        guard on != focusOn else { return }
        focusOn = on
        restartWalk()
        syncPack()
    }

    private func clearFocus() {
        dropSwap(focusBubble); focusBubble?.removeFromSuperlayer(); focusBubble = nil
        awakeBubble?.removeFromSuperlayer(); awakeBubble = nil
    }

    /// The hourglass over the sprite's head while a Focus runs (two frames, the sand falls).
    private func addFocus(_ t: Track) {
        guard focusOn, !blocked(.focus), !asleep, let parent = axis(t), let a = Bubble.focusAArt, let c = Bubble.focusBArt else { return }
        let bub = makeBubble(a)
        let b = bub.holder
        b.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        let sand = CAKeyframeAnimation(keyPath: "contents")
        sand.values = [a.glyph, c.glyph]; sand.calculationMode = .discrete; sand.duration = 1.4; sand.repeatCount = .infinity
        bub.glyph.add(sand, forKey: "sand")
        keepUpright(bub.glyph, t)
        parent.addSublayer(b)
        focusBubble = b
    }

    /// A short celebration: three hops and a heart (the end of a Focus).
    func celebrate() {
        guard window.isVisible, !asleep, claude == .none, !reduceMotion else { return }
        let own = gesture(["Hop"], times: 1)
        if !own {
            let cheer = CAKeyframeAnimation(keyPath: "position.y")
            cheer.values = [0, 8, 0]; cheer.isAdditive = true; cheer.duration = 0.4; cheer.repeatCount = 3
            spriteLayer.add(cheer, forKey: "cheer")
        }
        emote(Bubble.heartArt, delay: 0.1)
        if !own { holdPack(.cheer, for: 1.6) }
    }

    // MARK: Music

    /// Spotify / Music started or stopped: rebuild the walk so the effect is added or removed.
    func setMusic(_ on: Bool) {
        guard on != musicOn else { return }
        musicOn = on
        if !on { musicCover = nil; clearMusic() }   // the bubble and notes go this instant, never left riding a walk that is about to be rebuilt
        restartWalk()
        syncPack()
        if window.isVisible, !transitioning { layout() }   // the rebuild happens now, in the same step
    }

    /// A new track's cover pops up for a moment (with a little hop) and goes again.
    func coverPop(_ art: BubbleArt) { songHop(); songCover(art) }

    /// A new song: one short hop of the sprite layer. No gesture, no art swap, no layout, no bubble move (the music bubble rides the axis layer, not the sprite).
    private var lastSongHopAt: CFTimeInterval = 0
    func songHop() {
        #if SELFTEST
        if !(window.isVisible && !asleep && !transitioning && !reduceMotion) || CACurrentMediaTime() - lastSongHopAt <= 0.3 { WWLog.write("hopRefused", "visible=\(window.isVisible) asleep=\(asleep) transitioning=\(transitioning) reduce=\(reduceMotion) sinceLast=\(String(format: "%.2f", CACurrentMediaTime() - lastSongHopAt))") }
        #endif
        guard window.isVisible, !asleep, !transitioning, !reduceMotion else { return }   // not tied to the music bubble: it hops over Claude, builds and Focus like every one-shot
        // One at a time, by the clock: a finished animation stays queryable until the next Core Animation commit, and an idle bar makes none,
        // so asking the layer refused hops at random (and always while Claude held the bar steady).
        let nowT = CACurrentMediaTime()
        guard nowT - lastSongHopAt > 0.3 else { return }
        lastSongHopAt = nowT
        let hop = CAKeyframeAnimation(keyPath: "position.y")
        hop.values = [0, 6, 0]; hop.keyTimes = [0, 0.4, 1]; hop.isAdditive = true
        hop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        hop.duration = 0.3
        #if SELFTEST
        WWLog.write("hop", "key=songHop")
        #endif
        spriteLayer.add(hop, forKey: "songHop")
    }

    private var songPop: (art: BubbleArt, until: CFTimeInterval, token: Int, holder: ObjectIdentifier)?
#if SELFTEST
    private var songPopToken = 0 { didSet { WWLog.flag("songPopToken", oldValue, songPopToken) } }
#else
    private var songPopToken = 0
#endif

    /// The new song's picture pops on the music bubble that is already up, in place, for 2.5 s; then the bubble goes back to its cover or notes. No second
    /// bubble, no saved-animation copies, no walk rebuild. With no music bubble (priority, asleep, hidden) nothing happens.
    func songCover(_ art: BubbleArt?) {
        guard let art, let holder = musicBubble, let glyph = glyphOf(holder) else { return }
        songPopToken += 1
        let token = songPopToken
        songPop = (art, CACurrentMediaTime() + 2.5, token, ObjectIdentifier(holder))
        noActions { glyph.removeAnimation(forKey: "notes"); glyph.contents = art.glyph }
        let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.7, 1.2, 1]; pop.keyTimes = [0, 0.5, 1]; pop.duration = 0.2
        holder.sublayers?.first?.add(pop, forKey: "songPop")
        DispatchQueue.main.asyncAfter(owner: "Walker:1416", deadline: .now() + 2.5) { [weak self] in   // one-shot
            guard let self, self.songPop?.token == token else { return }   // a later pop carries on
            self.songPop = nil
            if let h = self.musicBubble, let g = self.glyphOf(h) { self.noActions { self.applyMusicGlyph(g) } }
        }
    }

    /// A layout rebuilt the music bubble during the pop: the new one shows the song's picture for what is left of the 2.5 s.
    private func reapplySongPop() {
        guard let p = songPop else { return }
        guard CACurrentMediaTime() < p.until else { songPop = nil; return }
        guard let h = musicBubble, ObjectIdentifier(h) != p.holder, let g = glyphOf(h) else { return }
        songPop?.holder = ObjectIdentifier(h)
        noActions { g.removeAnimation(forKey: "notes"); g.contents = p.art.glyph }
    }

    /// Shows an album cover in the music bubble in place of the notes (nil goes back to the notes). Swaps the glyph in place:
    /// no walk rebuild, so it is cheap to call on every track change.
    func setCover(_ art: BubbleArt?) {
        guard musicOn || art == nil else { return }
        musicCover = art
        guard let holder = musicBubble, let glyph = glyphOf(holder) else { return }
        applyMusicGlyph(glyph)
        if (art != nil) != (musicNotes != nil) { syncMusicNotes() }   // a new track's cover keeps the notes drifting
    }

    /// With an album cover in the bubble the notes come back as three ♪ ♫ ♪ drifting up beside it, like the sleeping z's. They hang
    /// from the same axis layer as the bubble (so they sit on the bubble's side and move with the walk); each glyph is kept upright.
    private func syncMusicNotes() {
        musicNotes?.removeFromSuperlayer(); musicNotes = nil
        guard musicCover != nil, let track = musicTrack, let parent = musicBubble?.superlayer else { return }
        let box = CALayer()
        box.bounds = .zero; box.anchorPoint = .zero
        box.position = CGPoint(x: effDX + (bubbleFlip ? -14 : 14), y: bubbleBaseY + bubbleDY + 4)
        for (i, glyph) in ["♪", "♫", "♪"].enumerated() {
            let wrap = CALayer()
            wrap.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
            wrap.opacity = 0
            let n = CATextLayer()
            n.string = glyph
            n.font = NSFont.boldSystemFont(ofSize: 11)
            n.fontSize = 11
            n.foregroundColor = CGColor(gray: 1, alpha: 1)
            n.shadowColor = CGColor(gray: 0, alpha: 1)
            n.shadowOpacity = 0.7; n.shadowRadius = 1; n.shadowOffset = .zero
            n.contentsScale = window.backingScaleFactor
            n.alignmentMode = .center
            n.bounds = wrap.bounds
            n.position = CGPoint(x: 7, y: 7)
            keepUpright(n, track)
            wrap.addSublayer(n)
            box.addSublayer(wrap)
            if reduceMotion { wrap.opacity = 0.9; wrap.position = CGPoint(x: CGFloat(i) * 6, y: CGFloat(i) * 5); continue }
            let up = CABasicAnimation(keyPath: "position.y"); up.fromValue = 0; up.toValue = 12; up.isAdditive = true
            let side = CABasicAnimation(keyPath: "position.x"); side.fromValue = 0; side.toValue = 7; side.isAdditive = true
            let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.2, 0.65, 1]
            let group = CAAnimationGroup()
            group.animations = [up, side, fade]
            group.duration = 2.2
            group.repeatCount = .infinity
            group.beginTime = wrap.convertTime(CACurrentMediaTime(), from: nil) + Double(i) * 0.7
            wrap.add(group, forKey: "drift")
        }
        parent.addSublayer(box)
        musicNotes = box
    }

    private func applyMusicGlyph(_ glyph: CALayer) {
        glyph.removeAnimation(forKey: "notes")
        if let cover = musicCover {
            glyph.contents = cover.glyph
        } else if let single = Bubble.noteSingleArt, let double = Bubble.noteDoubleArt {
            glyph.contents = single.glyph
            let notes = CAKeyframeAnimation(keyPath: "contents")
            notes.values = [single.glyph, double.glyph]
            notes.calculationMode = .discrete
            notes.duration = 1.2
            notes.repeatCount = .infinity
            glyph.add(notes, forKey: "notes")   // only the glyph changes; the frame stays
        }
    }

    private func dropSwap(_ l: CALayer?) { if let l { iconSwaps[ObjectIdentifier(l)] = nil } }   // a removed bubble leaves no saved pictures behind

    private func clearMusic() {
        dropSwap(musicBubble); songPop = nil
        musicBubble?.removeFromSuperlayer(); musicBubble = nil
        musicNotes?.removeFromSuperlayer(); musicNotes = nil; musicTrack = nil
        spriteLayer.removeAnimation(forKey: "jiggle")
    }

    /// While music plays: the sprite jiggles slightly left and right, a speech bubble over its head alternates between a
    /// single note and a beamed pair. All render-server animations; the bubble is a window layer following the walk (not a
    /// sprite child, so it is never mirrored).
    private func addMusic(track: Track) {
        guard musicOn, !blocked(.music), !asleep, let parent = axis(track),
              let single = Bubble.noteSingleArt, Bubble.noteDoubleArt != nil else { return }
        let jiggle = CAKeyframeAnimation(keyPath: "position.x")   // additive, so the walk keeps going underneath
        jiggle.values = [0, -1.5, 1.5, -1.5, 1.5, 0]
        jiggle.isAdditive = true
        jiggle.duration = 0.6
        jiggle.repeatCount = .infinity
        spriteLayer.add(jiggle, forKey: "jiggle")
        let bub = makeBubble(single)
        let b = bub.holder
        b.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        applyMusicGlyph(bub.glyph)   // the notes, or the album cover when there is one
        keepUpright(bub.glyph, track)
        parent.addSublayer(b)
        musicBubble = b
        musicTrack = track
        syncMusicNotes()
    }

    private func clearPauseBubbles() {
        pauseBubbles.forEach { dropSwap($0); $0.removeFromSuperlayer() }
        pauseBubbles = []
    }

    /// While wandering, a speech bubble ("…" mostly, sometimes "?") shows above the sprite during each pause. They are
    /// layers riding the same keyframe timeline as the walk (not children of the sprite, so "?" is never mirrored).
    private func addPauseBubbles(legs: [Leg], track: Track) {
        let period = track.period, once = track.once
        guard !musicOn, claude == .none, buildTool == nil, !focusOn, let parent = axis(track) else { return }   // the music bubble takes the spot while music plays
        var spans: [[(Double, Double)]] = [[], []]   // [dots, question]
        var t = 0.0
        for l in legs {
            if l.to == l.from, l.dur >= 1.4 { spans[Double.random(in: 0..<1) < 0.7 ? 0 : 1].append((t, t + l.dur)) }
            t += l.dur
        }
        let y = bubbleBaseY
        for (k, list) in spans.enumerated() where !list.isEmpty {
            guard let art = k == 0 ? Bubble.dotsArt : Bubble.questionArt else { continue }
            let bub = makeBubble(art)
            let b = bub.holder
            b.position = CGPoint(x: effDX, y: y + bubbleDY)   // relative to the axis layer, which carries the walk and the flip
            b.opacity = 0

            var ts: [Double] = [0], vs: [Double] = [0]
            for (a, e) in list { ts += [a + 0.15, a + 0.3, e - 0.3, e - 0.15]; vs += [0, 1, 1, 0] }
            ts.append(period); vs.append(0)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = vs
            fade.keyTimes = ts.map { NSNumber(value: min(max($0 / period, 0), 1)) }
            fade.duration = period
            fade.repeatCount = once ? 1 : .infinity
            if once { fade.fillMode = .forwards; fade.isRemovedOnCompletion = false }
            b.add(fade, forKey: "fade")
            keepUpright(bub.glyph, track)
            parent.addSublayer(b)
            pauseBubbles.append(b)
        }
    }

    /// Sprite's left-edge x and whether it is heading right, from the running walk timeline.
    /// Where the buddy last stood on the bar (its left edge), kept so a recall with no walk running forms the ball there, never at the bar's left end.
    private var lastKnownX: CGFloat?

    /// The buddy's rectangle on screen while it walks (nil when hidden, asleep or between walks); used for hover-to-pet.
    func spriteScreenRect() -> NSRect? {
        guard window.isVisible, !asleep, !transitioning, let pos = positionOnTimeline() else { return nil }
        return NSRect(x: stageFrame.minX + pos.x, y: stageFrame.minY, width: sprite.size.width, height: stageFrame.height)
    }

    func currentPosition() -> (x: CGFloat, right: Bool)? {
        let r = positionOnTimeline()
        if let r { lastKnownX = r.x }
        return r
    }

    private func positionOnTimeline() -> (x: CGFloat, right: Bool)? {
        guard let w = walk else { return holdPoint }
        var t = CACurrentMediaTime() - w.start
        t = w.once ? min(t, w.period) : t.truncatingRemainder(dividingBy: w.period)
        var right = w.legs.first { $0.to != $0.from }.map { $0.to > $0.from } ?? true
        for l in w.legs {
            if l.to != l.from { right = l.to > l.from }
            if t < l.dur { return (l.from + (l.to - l.from) * CGFloat(t / l.dur), right) }
            t -= l.dur
        }
        return (w.legs.last?.to ?? 0, right)
    }

    /// Reports the distance walked since the last flush (to `onWalked`). Called whenever the timeline changes or hides.
    func flushStats() {
        let now = CACurrentMediaTime()
        defer { if statsMark != nil { statsMark = now } }
        guard let mark = statsMark, let w = walk else { return }
        let d = w.travelled(from: max(mark, w.start) - w.start, to: now - w.start)
        if d > 0 { onWalked?(d) }
    }

    func setSprite(_ new: Sprite) {
        baseSprite = new
        packCache = nil
        restCache = nil
        packState = .walk
        packArtShown = false
        transientPack = nil
        packHold?.cancel()
        swapArt(new)
        if asleep && !inBed { syncPack(sleeping: true); restartNap() }   // a reload while asleep (size, speed, save) must not drop the pack's sleeping art: the sleeper would turn onto its side
    }

    var linkProvider: ((String) -> (enter: Int, exit: Int)?)?   // where the walk hands over to an animation and takes over again (smart integration)
    private var artKey = "walk"
    var metricsProvider: ((String) -> (size: CGFloat, offset: CGFloat))?
    /// This buddy's working width in points (0 = none): the layer is never narrower. Set by the app when Smart Sync (or an edit) has worked it out.
    var canvasWidth: CGFloat = 0
    /// A saved size or stand height changed (a studio Save, Sync, the Height slider...): everything cached at the old numbers goes, the animation showing takes
    /// its new size and height, and a walk that mixes in pause pictures is built again (once, however many looks were written).
    func metricsChanged() {
        packCache = nil; restCache = nil
        if artKey != "walk", let m = metricsProvider?(artKey), m.size != artSize || m.offset != artOffset {
            artSize = m.size; artOffset = m.offset
            layout()
        }
        if idleMix {
            restartWalk()
            if !relayoutPending { relayoutPending = true; DispatchQueue.main.async { [weak self] in self?.relayoutPending = false; self?.layout() } }
        }
    }
    private var relayoutPending = false
    /// A new working width: the pictures already placed are put again at the next swap (nothing visible changes now).
    func canvasWidthChanged(_ w: CGFloat) { canvasWidth = w; packCache = nil; restCache = nil }
    private var artSize: CGFloat?, artOffset: CGFloat?   // the studio's size and stand height of the animation showing (nil = the buddy's own)
    private func swapArt(_ new: Sprite, key: String = "walk") {
        #if SELFTEST
        WWLog.write("swapArt", "key=\(key) h=\(Int(new.size.height)) asleep=\(asleep) tx=\(txDepth)"); defer { WWLog.checkBubbles() }
        #endif
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        if asleep, !inBed, key != "sleep", key != "walk" { return }   // asleep: only the sleep art (or the plain walk picture when a pack has none), never a gesture, extra or mood
        if key == "walk" { artSize = nil; artOffset = nil }
        else if let m = metricsProvider?(key) { artSize = m.size; artOffset = m.offset }
        // Coming back to the walk from an animation: carry on at the picture of the walk that looks like the animation's last one.
        var startFrame = 0
        if key == "walk", artKey != "walk", let l = linkProvider?(artKey), l.exit < new.frames.count { startFrame = l.exit }
        artKey = key
        sprite = new
        artBubble = key == "walk" ? nil : bubbleProvider?(key)   // this animation's own bubble nudge (nil = the bar's)
        noActions {   // an instant swap: no implicit cross-fade of the picture, no sliding of the new size
            spriteLayer.removeAnimation(forKey: "frames")
            // The layer is as wide as the sprite's working width (Smart Sync's `canvasWidth`) so a lunge or a shifted picture is never cut at the side; the picture
            // keeps its natural size, bottom-centred. Everything that places things uses `sprite.size.width` (the picture's own width), never this.
            spriteLayer.bounds = CGRect(x: 0, y: 0, width: max(new.layerWidth ?? new.size.width, canvasWidth), height: new.size.height)
            spriteLayer.contentsGravity = .center   // = .bottom for the layer's own pictures (same size); the pause pictures' bigger canvas grows equally up and down
            spriteLayer.contentsScale = new.pixelScale
            spriteLayer.contents = new.frames[min(startFrame, new.frames.count - 1)]
            startFrameAnimation(startFrame: startFrame)
            // An animation other than the walk is drawn IN FRONT of the bubbles (they are sublayers of the stage added after the sprite, so a
            // bubble's opaque box used to slice a lunge or swing with a straight vertical edge) and the bubbles stand clear of its wider picture.
            spriteLayer.zPosition = key == "walk" ? 0 : 10
            restandBubbles()
        }
        // A gesture (the hop of the menu "!", a cheer) swaps only the picture: the walk animation keeps running untouched, so there is no moment
        // where a rebuilt walk starts a little behind the buddy (the ghost behind it). The walk's x is the buddy's centre, so a wider or taller picture
        // stays centred; only the layer's own height is put right.
        if keepWalkSwap, !asleep, !transitioning, !idleMix, !tucking, claude != .waiting, !standsForMood, spriteLayer.animation(forKey: "walk") != nil {
            noActions { spriteLayer.position.y = new.size.height / 2 }
            return
        }
        restartWalk()
    }
#if SELFTEST
    private var keepWalkSwap = false { didSet { WWLog.flag("keepWalkSwap", oldValue, keepWalkSwap) } }
#else
    private var keepWalkSwap = false
#endif

    /// Re-adds the frame animation so a new `animationRate` takes effect.
    func restartFrames() {
        spriteLayer.removeAnimation(forKey: "frames")
        startFrameAnimation()
    }

    func setFlipped(_ f: Bool) { flipped = f; restartWalk() }

    func setSpeed(_ v: CGFloat) { speed = v; restartWalk() }

    /// Forces the next `layout` to rebuild the walk animation.
    func restartWalk() { currentWidth = -1; lastFrame = .null }

    /// Ends a recall / release in flight at once: its completions are voided, the ball layers go, the sprite layer is put back. The caller decides
    /// what happens next (hide, recall from here, or throw the buddy out again).
    func cancelTransition() {
        guard transitioning else { return }
        txBegin(); CATransaction.setDisableActions(true)
        defer { txCommit() }
        generation += 1
        transitioning = false
        for l in spriteLayer.superlayer?.sublayers ?? [] where l.name == "ball" { l.removeFromSuperlayer() }
        resetSpriteLayer()
        if !asleep { spriteLayer.transform = CATransform3DMakeScale(flipped ? -1 : 1, 1, 1) }
        spriteLayer.shadowOpacity = 0
        currentWidth = -1
        lastFrame = .null
    }

    #if SELFTEST
    /// Logs once, a run-loop turn after a phase should have ended, where the sprite layer's model and presentation disagree (a visible jump).
    func diagnose(_ phase: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let p = self.spriteLayer.presentation() else { return }
            let m = self.spriteLayer
            let dOp = abs(p.opacity - m.opacity), dX = abs(p.position.x - m.position.x), dY = abs(p.position.y - m.position.y)
            let dS = abs(p.transform.m11 - m.transform.m11)
            if dOp > 0.01 || dX > 0.5 || dY > 0.5 || dS > 0.01 {
                print("DIAG \(phase): model/presentation differ opacity \(m.opacity)/\(p.opacity) pos \(m.position)/\(p.position) scaleX \(m.transform.m11)/\(p.transform.m11)")
            } else { print("DIAG \(phase): ok") }
        }
    }
    #endif

    func hide() {
        if transitioning {   // cancels a recall / release in flight; the next layout rebuilds the walk
            generation += 1
            transitioning = false
            currentWidth = -1
        }
        flushStats()
        statsMark = nil
        txBegin(); CATransaction.setDisableActions(true)   // the window goes and the layers are reset in one commit
        if window.isVisible { window.orderOut(nil) }
        window.alphaValue = 1
        parked = false
        resetSpriteLayer()   // after the window is gone: resetting first showed the tiny buddy for a frame
        lastFrame = .null
        txCommit()
    }

    // MARK: Effects (one-shot Core Animations; nothing runs between them)

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Screen point -> the window's layer coordinates.
    private func local(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x - stageFrame.minX, y: p.y - stageFrame.minY) }

    /// The bar's width for ball geometry: `currentWidth` is -1 / 0 while a rebuild is pending, which pinned a ball to the bottom-left corner.
    private var barWidth: CGFloat { max(currentWidth, stageFrame.width, 1) }

    private func resetSpriteLayer() {
        spriteLayer.removeAnimation(forKey: "recall")
        spriteLayer.removeAnimation(forKey: "release")
        shadowLayer?.removeAnimation(forKey: "shadowIn"); shadowLayer?.removeAnimation(forKey: "shadowOut")
        spriteLayer.sublayers?.filter { $0.name == "spin" }.forEach { $0.removeFromSuperlayer() }   // the release's Rotate spin goes with it
        spriteLayer.opacity = 1
        spriteLayer.isHidden = false
        spriteLayer.shadowOpacity = 0
    }

    /// A one-pixel transparent picture (hides the walk picture while a layer above it plays another animation).
    private static let clearPicture: CGImage = {
        let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return c.makeImage()!
    }()

    private static let ballRed = CGColor(red: 0.93, green: 0.22, blue: 0.2, alpha: 1)

    /// A red ring that expands and fades, like a pokeball opening or closing.
    private func pop(at p: CGPoint) {
        guard let host = stageLayer else { return }
        func circle(_ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r), transform: nil) }
        let ring = CAShapeLayer()
        ring.fillColor = nil
        ring.strokeColor = Walker.ballRed
        ring.lineWidth = 2
        ring.path = circle(14)
        ring.opacity = 0
        host.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "path"); grow.fromValue = circle(2); grow.toValue = circle(14)
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.3
        txBegin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: nil)
        txCommit()
    }

    /// Which ball to throw (an occasion can earn a Great or Master Ball) and the buddy's types (for the flair where it appears); set by the app.
    var ballKindProvider: (() -> BallLogo.Kind)?
    var typesProvider: (() -> [String])?

    /// The little click when the ball shuts: a few bright pixels fly out.
    private func spark(at p: CGPoint) {
        guard let host = stageLayer else { return }
        var bits: [CALayer] = []
        txBegin()
        CATransaction.setCompletionBlock { bits.forEach { $0.removeFromSuperlayer() } }
        for i in 0..<6 {
            let a = CGFloat(i) / 6 * 2 * .pi + 0.3
            let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: 3, height: 3); l.position = p
            l.backgroundColor = (i % 2 == 0 ? NSColor.white : NSColor(srgbRed: 1, green: 0.9, blue: 0.3, alpha: 1)).cgColor
            l.opacity = 0
            host.addSublayer(l); bits.append(l)
            let move = CABasicAnimation(keyPath: "position"); move.fromValue = p; move.toValue = CGPoint(x: p.x + cos(a) * 14, y: p.y + sin(a) * 11)
            let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [1, 1, 0]; fade.keyTimes = [0, 0.5, 1]
            let g = CAAnimationGroup(); g.animations = [move, fade]; g.duration = 0.35; g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(g, forKey: nil)
        }
        txCommit()
    }

    /// Flair where the ball opens, from the buddy's type. Every type has its own shapes and motion: real flames for fire, sine waves and drops for
    /// water, zigzag bolts for electric, spinning leaves for grass, crystals for ice, tumbling shards for rock, and so on (`FlairShape`).
    /// One-shot layers, gone after about a second and a half.
    /// The lucky shiny's burst: 6-8 pixel stars fly out around the buddy for 0.9 s (one animation group per star, all removed on completion).
    /// Reduce Motion: one brief static glint instead. Render-server only; nothing runs afterwards.
    func shinySparkle() {
        guard let host = stageLayer, window.isVisible, !asleep else { return }
        let pos = positionOnTimeline()?.x ?? lastKnownX ?? host.bounds.midX
        let c = CGPoint(x: pos + sprite.size.width / 2, y: max(stageFrame.height * 0.5, 8))
        let gold = NSColor(srgbRed: 1, green: 0.85, blue: 0.2, alpha: 1)
        func star(_ s: CGFloat) -> CAShapeLayer {   // a four-point pixel star: a plus with a white core
            let l = CAShapeLayer()
            l.bounds = CGRect(x: 0, y: 0, width: s, height: s)
            let p = CGMutablePath(), t = s / 3
            p.addRect(CGRect(x: t, y: 0, width: t, height: s)); p.addRect(CGRect(x: 0, y: t, width: s, height: t))
            l.path = p; l.fillColor = gold.cgColor; l.strokeColor = NSColor.white.cgColor; l.lineWidth = 0.5
            l.magnificationFilter = .nearest
            return l
        }
        var bits: [CALayer] = []
        txBegin()
        CATransaction.setCompletionBlock { bits.forEach { $0.removeFromSuperlayer() } }
        let count = reduceMotion ? 1 : Int.random(in: 6...8)
        for i in 0..<count {
            let s = star(CGFloat.random(in: 6...10))
            let angle = (CGFloat(i) / CGFloat(count)) * 2 * .pi + CGFloat.random(in: -0.3...0.3)
            let dist = CGFloat.random(in: 18...34)
            s.position = reduceMotion ? CGPoint(x: c.x, y: c.y + 12) : c
            s.opacity = 0
            host.addSublayer(s); bits.append(s)
            let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.15, 0.6, 1]
            if reduceMotion {
                let g = CAAnimationGroup(); g.animations = [fade]; g.duration = 0.5; g.fillMode = .backwards
                s.add(g, forKey: nil)
            } else {
                let move = CABasicAnimation(keyPath: "position")
                move.fromValue = NSValue(point: c); move.toValue = NSValue(point: CGPoint(x: c.x + cos(angle) * dist, y: c.y + sin(angle) * dist * 0.7))
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                let spin = CAKeyframeAnimation(keyPath: "transform.scale"); spin.values = [0.3, 1.2, 0.8]; spin.keyTimes = [0, 0.3, 1]
                let g = CAAnimationGroup(); g.animations = [move, fade, spin]; g.duration = 0.9; g.fillMode = .backwards
                s.add(g, forKey: nil)
            }
        }
        txCommit()
    }

    private func typeFlair(_ types: [String], at p: CGPoint) {
        guard let host = stageLayer, !reduceMotion, !types.isEmpty else { return }
        var bits: [CALayer] = []
        txBegin()
        CATransaction.setCompletionBlock { bits.forEach { $0.removeFromSuperlayer() } }
        for (ti, t) in types.prefix(2).enumerated() {
            let color = Pokedex.color(forType: t)
            // A soft flash of the type's colour where it starts, so the whole thing reads as an event; a shockwave ring only for the "energy" types.
            for (k, final) in [(0, CGFloat(2.8)), (1, CGFloat(1.8))] {
                if k == 0 && !["electric", "fighting", "dragon", "psychic", "fairy", "steel"].contains(t) { continue }
                let wave = CALayer()
                wave.bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
                wave.cornerRadius = 8
                wave.position = CGPoint(x: p.x, y: p.y + 8)
                wave.opacity = 0
                if k == 0 { wave.borderColor = color.cgColor; wave.borderWidth = 2.5 } else { wave.backgroundColor = color.withAlphaComponent(0.45).cgColor }
                wave.shadowColor = color.cgColor; wave.shadowOpacity = 1; wave.shadowRadius = 8; wave.shadowOffset = .zero
                host.addSublayer(wave); bits.append(wave)
                let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.3; grow.toValue = final
                let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 0]; fade.keyTimes = [0, 0.12, 1]
                let g = CAAnimationGroup(); g.animations = [grow, fade]; g.duration = k == 0 ? 0.8 : 0.5
                g.timingFunction = CAMediaTimingFunction(name: .easeOut); g.fillMode = .backwards
                wave.add(g, forKey: nil)
            }
            flairParticles(t, color: color, count: ti == 0 ? 1 : 0, at: p, host: host, bits: &bits)
        }
        txCommit()
    }

    /// The particles of one type. `count` is 1 for the buddy's first type (the full show) and 0 for its second (a lighter version).
    private func flairParticles(_ t: String, color: NSColor, count full: Int, at p: CGPoint, host: CALayer, bits: inout [CALayer]) {
        let scale: Int = full == 1 ? 1 : 0   // 0 = lighter
        func n(_ a: Int) -> Int { scale == 1 ? a : max(a / 2, 2) }
        func R(_ a: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: a) }
        func shape(_ path: CGPath, w: CGFloat, h: CGFloat, fill: NSColor?, stroke: NSColor? = nil, lw: CGFloat = 1, glow: Bool = false, at pos: CGPoint) -> CAShapeLayer {
            let l = CAShapeLayer()
            l.bounds = CGRect(x: 0, y: 0, width: w, height: h)
            l.path = path
            l.fillColor = fill?.cgColor
            l.strokeColor = stroke?.cgColor; l.lineWidth = lw; l.lineJoin = .round; l.lineCap = .round
            if glow { l.shadowColor = (stroke ?? fill ?? color).cgColor; l.shadowOpacity = 1; l.shadowRadius = 3; l.shadowOffset = .zero }
            l.position = pos; l.opacity = 0
            host.addSublayer(l); bits.append(l)
            return l
        }
        func play(_ l: CALayer, _ anims: [CAAnimation], _ dur: Double, delay: Double = 0, ease: Bool = true) {
            let g = CAAnimationGroup(); g.animations = anims; g.duration = dur
            g.beginTime = CACurrentMediaTime() + delay; g.fillMode = .backwards
            if ease { g.timingFunction = CAMediaTimingFunction(name: .easeOut) }
            l.add(g, forKey: nil)
        }
        func kf(_ key: String, _ values: [Any], _ times: [Double]? = nil) -> CAKeyframeAnimation {
            let a = CAKeyframeAnimation(keyPath: key); a.values = values
            if let times { a.keyTimes = times.map { NSNumber(value: $0) } }
            return a
        }
        func path(_ pts: [CGPoint]) -> CAKeyframeAnimation { kf("position", pts.map { NSValue(point: $0) }) }
        func fade(_ peak: Float = 1) -> CAKeyframeAnimation { kf("opacity", [0, peak, peak, 0], [0, 0.12, 0.65, 1]) }
        func lighter(_ c: NSColor, _ f: CGFloat) -> NSColor { c.blended(withFraction: f, of: .white) ?? c }
        func darker(_ c: NSColor, _ f: CGFloat) -> NSColor { c.blended(withFraction: f, of: .black) ?? c }
        let base = CGPoint(x: p.x, y: p.y + 6)

        switch t {
        case "fire":   // real flames: teardrops that lick upward, swaying, shrinking as they go
            let cols = [color, NSColor(red: 1, green: 0.82, blue: 0.2, alpha: 1), NSColor(red: 0.95, green: 0.3, blue: 0.1, alpha: 1)]
            for i in 0..<n(7) {
                let w = R(6...10), h = w * R(1.5...2)
                let sx = p.x + R(-9...9), y0 = base.y
                let l = shape(FlairShape.flame(w, h), w: w, h: h, fill: cols[i % 3], glow: true, at: CGPoint(x: sx, y: y0))
                let rise = R(30...54)
                play(l, [path([CGPoint(x: sx, y: y0), CGPoint(x: sx + R(-3...3), y: y0 + rise * 0.4), CGPoint(x: sx + R(-4...4), y: y0 + rise * 0.75), CGPoint(x: sx + R(-3...3), y: y0 + rise)]),
                         fade(), kf("transform.scale", [0.4, 1, 0.8, 0.2], [0, 0.2, 0.65, 1])], Double(R(0.9...1.4)), delay: Double(i) * 0.02, ease: false)
            }
            if scale == 1 {   // a bigger fire right where it stands, flickering
                for (j, dx) in [CGFloat(-5), 0, 5].enumerated() {
                    let w: CGFloat = 16, h: CGFloat = 26
                    let l = shape(FlairShape.flame(w, h), w: w, h: h, fill: j == 1 ? cols[1] : cols[0], glow: true, at: CGPoint(x: p.x + dx, y: p.y + h / 2))
                    play(l, [kf("opacity", [0, 1, 1, 0], [0, 0.1, 0.7, 1]), kf("transform.scale.y", [0.2, 1, 0.8, 1.1, 0.3], [0, 0.2, 0.45, 0.7, 1])], 1.0, delay: Double(j) * 0.05)
                }
            }
        case "water":   // waves rolling out along the bar and drops thrown up
            for k in 0..<(scale == 1 ? 3 : 2) {
                let w: CGFloat = 22 + CGFloat(k) * 4, amp: CGFloat = 2.5
                let l = shape(FlairShape.wave(w, amp, periods: 2), w: w, h: amp * 2, fill: nil, stroke: k % 2 == 0 ? color : lighter(color, 0.55), lw: 2.4, at: CGPoint(x: p.x, y: p.y + 3 + CGFloat(k) * 4))
                let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1
                let up = CABasicAnimation(keyPath: "position.y"); up.fromValue = p.y + 3 + CGFloat(k) * 4; up.toValue = p.y + 10 + CGFloat(k) * 7
                let sx = CABasicAnimation(keyPath: "transform.scale.x"); sx.fromValue = 0.5; sx.toValue = 1.1
                play(l, [draw, up, sx, fade()], 1.1, delay: Double(k) * 0.12)
            }
            for i in 0..<n(6) {
                let w = R(5...7), h = w * 1.4, side = CGFloat(i) / CGFloat(max(n(6) - 1, 1)) * 2 - 1
                let start = CGPoint(x: p.x + side * 3, y: p.y + 6), top = CGPoint(x: p.x + side * 8, y: p.y + R(34...50)), end = CGPoint(x: p.x + side * 13, y: p.y + 2)
                let l = shape(FlairShape.drop(w, h), w: w, h: h, fill: i % 3 == 0 ? lighter(color, 0.5) : color, at: start)
                play(l, [path([start, top, end]), fade(), kf("transform.scale", [0.6, 1, 0.7], [0, 0.4, 1])], Double(R(0.8...1.2)), delay: 0.1 + Double(i) * 0.02, ease: false)
            }
        case "electric":   // crackling zigzag bolts, flickering, with sparks
            let yellow = NSColor(red: 1, green: 0.9, blue: 0.2, alpha: 1)
            for i in 0..<n(4) {
                let a = (i % 2 == 0 ? CGFloat.pi / 2 : CGFloat.pi / 2 + (i < 2 ? 0.55 : -0.55)) + R(-0.15...0.15), len = R(18...28)
                let l = shape(FlairShape.bolt(len), w: len, h: 10, fill: nil, stroke: i % 2 == 0 ? yellow : .white, lw: 2, glow: true, at: CGPoint(x: p.x + cos(a) * len / 2, y: base.y + sin(a) * len / 2 * 0.8))
                l.transform = CATransform3DMakeRotation(a, 0, 0, 1)
                let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1; draw.duration = 0.12
                let flick = kf("opacity", [0, 1, 0.2, 1, 0.3, 1, 0], [0, 0.1, 0.25, 0.4, 0.6, 0.8, 1])
                play(l, [draw, flick], 0.65, delay: Double(i % 4) * 0.07, ease: false)
            }
            for i in 0..<n(5) {
                let a = R(0.4...(CGFloat.pi - 0.4)), d = R(16...30)
                let l = shape(CGPath(rect: CGRect(x: 0, y: 0, width: 3, height: 3), transform: nil), w: 3, h: 3, fill: yellow, glow: true, at: base)
                play(l, [path([base, CGPoint(x: base.x + cos(a) * d, y: base.y + sin(a) * d * 0.8)]), kf("opacity", [0, 1, 0], [0, 0.1, 1])], Double(R(0.4...0.8)), delay: Double(i) * 0.02)
            }
        case "grass":   // leaves spinning up in a spiral
            let greens = [color, lighter(color, 0.3), darker(color, 0.25)]
            for i in 0..<n(6) {
                let w = R(8...11), h = w * 0.5, a0 = R(0...(2 * .pi)), turn: CGFloat = i % 2 == 0 ? 1 : -1
                let l = shape(FlairShape.leaf(w, h), w: w, h: h, fill: greens[i % 3], stroke: darker(color, 0.4), lw: 0.5, at: base)
                var pts: [CGPoint] = []
                for s in 0...5 { let f = CGFloat(s) / 5; let a = a0 + turn * f * 3.2; pts.append(CGPoint(x: p.x + cos(a) * (3 + 8 * f), y: base.y + 4 + f * R(30...46) + sin(a) * 2)) }
                play(l, [path(pts), fade(), kf("transform.rotation.z", [0, turn * 4 * CGFloat.pi])], Double(R(1.0...1.5)), delay: Double(i) * 0.03, ease: false)
            }
        case "bug":   // a swarm of tiny buzzing dots on jittery paths
            for i in 0..<n(7) {
                let sz = R(3...4)
                let l = shape(CGPath(ellipseIn: CGRect(x: 0, y: 0, width: sz, height: sz), transform: nil), w: sz, h: sz, fill: i % 3 == 0 ? NSColor(white: 0.1, alpha: 1) : color, at: base)
                var pts = [base]
                for _ in 0..<8 { pts.append(CGPoint(x: p.x + R(-11...11), y: base.y + R(4...40))) }
                play(l, [path(pts), fade()], Double(R(1.0...1.5)), delay: Double(i) * 0.02, ease: false)
            }
        case "flying":   // wind streaks sweeping across and feathers sinking
            for k in 0..<(scale == 1 ? 3 : 2) {
                let w: CGFloat = R(14...20), dir: CGFloat = k % 2 == 0 ? 1 : -1, y = p.y + 8 + CGFloat(k) * 9
                let l = shape(FlairShape.arc(w, 8), w: w, h: 8, fill: nil, stroke: .white, lw: 1.6, at: CGPoint(x: p.x - dir * 10, y: y))
                l.transform = CATransform3DMakeScale(dir, 1, 1)
                let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1
                play(l, [draw, path([CGPoint(x: p.x - dir * 10, y: y), CGPoint(x: p.x + dir * 12, y: y + 4)]), fade(0.9)], 0.8, delay: Double(k) * 0.08)
            }
            for i in 0..<n(4) {
                let w = R(9...12), h = w * 0.4, sx = p.x + R(-9...9)
                let l = shape(FlairShape.leaf(w, h), w: w, h: h, fill: i % 2 == 0 ? .white : lighter(color, 0.3), stroke: color, lw: 0.6, at: CGPoint(x: sx, y: p.y + 38))
                play(l, [path([CGPoint(x: sx, y: p.y + 38), CGPoint(x: sx + 10, y: p.y + 28), CGPoint(x: sx - 8, y: p.y + 18), CGPoint(x: sx + 6, y: p.y + 6)]), fade(), kf("transform.rotation.z", [0.4, -0.5, 0.5, -0.3])], Double(R(1.1...1.6)), delay: Double(i) * 0.04, ease: false)
            }
        case "ice":   // snowflakes and crystals falling and turning
            for i in 0..<n(6) {
                let sx = p.x + R(-11...11), top = p.y + R(30...44)
                let l: CAShapeLayer
                if i % 2 == 0 { let s = R(8...12); l = shape(FlairShape.snowflake(s), w: s, h: s, fill: nil, stroke: .white, lw: 1.3, glow: true, at: CGPoint(x: sx, y: top)) }
                else { let w = R(5...8); l = shape(FlairShape.diamond(w, w * 1.7), w: w, h: w * 1.7, fill: lighter(color, 0.4), stroke: .white, lw: 0.6, at: CGPoint(x: sx, y: top)) }
                play(l, [path([CGPoint(x: sx, y: top), CGPoint(x: sx + R(-8...8), y: p.y + 4)]), fade(), kf("transform.rotation.z", [0, (i % 2 == 0 ? 1 : -1) * 3.2])], Double(R(1.1...1.6)), delay: Double(i) * 0.04)
            }
        case "rock":   // chunks thrown up that tumble back down, plus dust
            for i in 0..<n(5) {
                let s = R(6...9), side = R(-1...1)
                let l = shape(FlairShape.shard(s), w: s, h: s, fill: i % 2 == 0 ? color : darker(color, 0.3), stroke: darker(color, 0.6), lw: 0.8, at: base)
                let top = CGPoint(x: p.x + side * 7, y: p.y + R(26...44)), end = CGPoint(x: p.x + side * 13, y: p.y + 2)
                play(l, [path([base, CGPoint(x: (base.x + top.x) / 2, y: top.y - 4), top, CGPoint(x: (top.x + end.x) / 2, y: top.y - 14), end]), kf("opacity", [0, 1, 1, 1, 0], [0, 0.05, 0.6, 0.85, 1]), kf("transform.rotation.z", [0, CGFloat(side) * 9])], Double(R(0.9...1.3)), delay: Double(i) * 0.02, ease: false)
            }
            for i in 0..<n(2) {
                let sz = R(10...13)
                let l = shape(CGPath(ellipseIn: CGRect(x: 0, y: 0, width: sz, height: sz), transform: nil), w: sz, h: sz, fill: lighter(color, 0.3).withAlphaComponent(0.6), at: CGPoint(x: p.x, y: p.y + 4))
                let side = CGFloat(i) / CGFloat(max(n(2) - 1, 1)) * 2 - 1
                play(l, [path([CGPoint(x: p.x, y: p.y + 4), CGPoint(x: p.x + side * 14, y: p.y + 10)]), fade(0.7), kf("transform.scale", [0.4, 1.8])], 0.9)
            }
        case "ground":   // the earth cracks: lines running along the bar, flying dirt and dust
            for k in 0..<(scale == 1 ? 2 : 1) {
                let w: CGFloat = 20, dir: CGFloat = k == 1 ? -1 : 1
                let l = shape(FlairShape.bolt(w, segments: 7), w: w, h: 10, fill: nil, stroke: darker(color, 0.55), lw: 2, at: CGPoint(x: p.x + dir * w / 2, y: p.y + 2 + CGFloat(k)))
                l.transform = CATransform3DMakeScale(dir, 1, 1)
                let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1
                play(l, [draw, kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.7, 1])], 1.2, delay: Double(k) * 0.08)
            }
            for i in 0..<n(5) {
                let s = R(4...7), side = R(-1...1)
                let l = shape(FlairShape.shard(s), w: s, h: s, fill: i % 2 == 0 ? color : darker(color, 0.35), at: base)
                let top = CGPoint(x: p.x + side * 6, y: p.y + R(18...34)), end = CGPoint(x: p.x + side * 12, y: p.y + 2)
                play(l, [path([base, top, end]), fade(), kf("transform.rotation.z", [0, CGFloat(side) * 6])], Double(R(0.7...1.1)), delay: Double(i) * 0.015, ease: false)
            }
            for i in 0..<n(2) {
                let sz = R(10...13), side = CGFloat(i) / CGFloat(max(n(2) - 1, 1)) * 2 - 1
                let l = shape(CGPath(ellipseIn: CGRect(x: 0, y: 0, width: sz, height: sz), transform: nil), w: sz, h: sz, fill: lighter(color, 0.35).withAlphaComponent(0.55), at: CGPoint(x: p.x, y: p.y + 4))
                play(l, [path([CGPoint(x: p.x, y: p.y + 4), CGPoint(x: p.x + side * 14, y: p.y + R(8...16))]), fade(0.7), kf("transform.scale", [0.4, 2.2])], 1.0)
            }
        case "normal":   // white stars pop outward
            for i in 0..<n(5) {
                let s = R(8...11), a = CGFloat(i) / CGFloat(n(5)) * CGFloat.pi + 0.3, d = R(22...38)
                let l = shape(FlairShape.sparkle(s), w: s, h: s, fill: i % 2 == 0 ? .white : lighter(color, 0.5), stroke: color, lw: 0.6, at: base)
                play(l, [path([base, CGPoint(x: p.x + cos(a) * d * 0.3, y: base.y + sin(a) * d)]), fade(), kf("transform.scale", [0.2, 1.3, 0.6], [0, 0.35, 1]), kf("transform.rotation.z", [0, 1.5])], Double(R(0.7...1.1)), delay: Double(i) * 0.01)
            }
        case "fighting":   // an impact star with speed lines
            let s: CGFloat = 26
            let star = shape(FlairShape.burst(s), w: s, h: s, fill: color, stroke: .white, lw: 1.2, glow: true, at: CGPoint(x: p.x, y: p.y + 12))
            play(star, [kf("transform.scale", [0.2, 1.7, 1.4], [0, 0.35, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.08, 0.5, 1]), kf("transform.rotation.z", [-0.3, 0.2])], 0.6)
            for i in 0..<n(6) {
                let a = CGFloat(i) / CGFloat(n(6)) * 2 * .pi, len = R(8...12)
                let l = shape(CGPath(rect: CGRect(x: 0, y: 0, width: len, height: 2), transform: nil), w: len, h: 2, fill: i % 2 == 0 ? .white : color, at: CGPoint(x: p.x + cos(a) * 14, y: p.y + 12 + sin(a) * 12))
                l.transform = CATransform3DMakeRotation(a, 0, 0, 1)
                play(l, [path([CGPoint(x: p.x + cos(a) * 14, y: p.y + 12 + sin(a) * 12), CGPoint(x: p.x + cos(a) * 22, y: p.y + 12 + sin(a) * 26)]), fade()], 0.55, delay: 0.05)
            }
        case "dragon":   // fiery diamonds spiralling up around the buddy
            for i in 0..<n(7) {
                let w = R(5...7), a0 = CGFloat(i) / CGFloat(n(7)) * 2 * .pi * 2, f = CGFloat(i) / CGFloat(n(7))
                let l = shape(FlairShape.diamond(w, w * 1.6), w: w, h: w * 1.6, fill: i % 3 == 0 ? NSColor(red: 1, green: 0.7, blue: 0.2, alpha: 1) : color, glow: true, at: base)
                var pts: [CGPoint] = []
                for s in 0...6 { let q = CGFloat(s) / 6; let a = a0 + q * 5; pts.append(CGPoint(x: p.x + cos(a) * (6 + 5 * q), y: base.y + q * (24 + 28 * f))) }
                play(l, [path(pts), fade(), kf("transform.rotation.z", [0, 6])], Double(R(1.1...1.6)), delay: Double(i) * 0.03, ease: false)
            }
        case "psychic":   // concentric rings pulsing outward and sparkles orbiting
            for k in 0..<(scale == 1 ? 3 : 2) {
                let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: 18, height: 18); l.cornerRadius = 9
                l.borderColor = (k % 2 == 0 ? color : lighter(color, 0.5)).cgColor; l.borderWidth = 2; l.position = CGPoint(x: p.x, y: p.y + 12); l.opacity = 0
                l.shadowColor = color.cgColor; l.shadowOpacity = 1; l.shadowRadius = 4; l.shadowOffset = .zero
                host.addSublayer(l); bits.append(l)
                play(l, [kf("transform.scale", [0.3, 1.7]), fade()], 1.0, delay: Double(k) * 0.14)
            }
            for i in 0..<n(4) {
                let s = R(6...8), a0 = CGFloat(i) / CGFloat(n(4)) * 2 * .pi
                let l = shape(FlairShape.sparkle(s), w: s, h: s, fill: lighter(color, 0.6), glow: true, at: base)
                var pts: [CGPoint] = []
                for q in 0...8 { let a = a0 + CGFloat(q) / 8 * 3.5; pts.append(CGPoint(x: p.x + cos(a) * 11, y: p.y + 16 + sin(a) * 16)) }
                play(l, [path(pts), fade(), kf("transform.scale", [0.4, 1.2, 0.4], [0, 0.5, 1])], 1.1, delay: Double(i) * 0.03, ease: false)
            }
        case "fairy":   // twinkling sparkles floating up
            for i in 0..<n(6) {
                let s = R(7...11), sx = p.x + R(-10...10), y0 = p.y + R(2...14)
                let l = shape(FlairShape.sparkle(s), w: s, h: s, fill: i % 2 == 0 ? .white : lighter(color, 0.3), stroke: color, lw: 0.6, glow: true, at: CGPoint(x: sx, y: y0))
                play(l, [path([CGPoint(x: sx, y: y0), CGPoint(x: sx + R(-6...6), y: y0 + R(22...40))]), kf("opacity", [0, 1, 0.2, 1, 0], [0, 0.2, 0.4, 0.65, 1]), kf("transform.scale", [0.2, 1.2, 0.5, 1.1, 0.1], [0, 0.25, 0.5, 0.75, 1]), kf("transform.rotation.z", [0, 1.2])], Double(R(1.0...1.5)), delay: Double(i) * 0.04)
            }
        case "ghost":   // wisps drifting up, swaying
            for i in 0..<n(3) {
                let w = R(11...14), h = w * 1.1, sx = p.x + R(-8...8)
                let l = shape(FlairShape.ghost(w, h), w: w, h: h, fill: lighter(color, 0.15).withAlphaComponent(0.75), glow: true, at: CGPoint(x: sx, y: p.y + 4))
                play(l, [path([CGPoint(x: sx, y: p.y + 4), CGPoint(x: sx + 9, y: p.y + 20), CGPoint(x: sx - 9, y: p.y + 34), CGPoint(x: sx + 5, y: p.y + 50)]), fade(0.85), kf("transform.scale", [0.4, 1, 1.15])], Double(R(1.2...1.7)), delay: Double(i) * 0.08, ease: false)
            }
        case "dark":   // shadow crescents spiralling inward
            let ink = NSColor(red: 0.12, green: 0.08, blue: 0.2, alpha: 1)
            for i in 0..<n(5) {
                let r = R(5...7), a0 = CGFloat(i) / CGFloat(n(5)) * 2 * .pi
                let l = shape(FlairShape.crescent(r), w: r * 2, h: r * 2, fill: i % 2 == 0 ? ink : color, glow: true, at: base)
                var pts: [CGPoint] = []
                for q in 0...8 { let f = CGFloat(q) / 8; let a = a0 + f * 4; pts.append(CGPoint(x: p.x + cos(a) * (16 - 14 * f), y: p.y + 14 + sin(a) * (26 - 22 * f))) }
                play(l, [path(pts), fade(), kf("transform.rotation.z", [0, 8]), kf("transform.scale", [1.2, 0.5])], 1.0, delay: Double(i) * 0.03, ease: false)
            }
        case "poison":   // bubbles wobbling up and popping
            for i in 0..<n(6) {
                let d = R(5...9), sx = p.x + R(-9...9)
                let l = shape(CGPath(ellipseIn: CGRect(x: 0, y: 0, width: d, height: d), transform: nil), w: d, h: d, fill: color.withAlphaComponent(0.4), stroke: lighter(color, 0.4), lw: 1.2, at: CGPoint(x: sx, y: p.y + 3))
                let top = p.y + R(30...54)
                play(l, [path([CGPoint(x: sx, y: p.y + 3), CGPoint(x: sx + 6, y: p.y + (top - p.y) * 0.35), CGPoint(x: sx - 6, y: p.y + (top - p.y) * 0.7), CGPoint(x: sx + 3, y: top)]), kf("opacity", [0, 1, 1, 0.9, 0], [0, 0.1, 0.6, 0.9, 1]), kf("transform.scale", [0.4, 1, 1, 1.5], [0, 0.3, 0.85, 1])], Double(R(1.0...1.5)), delay: Double(i) * 0.05, ease: false)
            }
        case "steel":   // glints and a shine sweeping across
            let sh = shape(CGPath(rect: CGRect(x: 0, y: 0, width: 6, height: 26), transform: nil), w: 6, h: 26, fill: NSColor.white.withAlphaComponent(0.85), glow: true, at: CGPoint(x: p.x - 12, y: p.y + 13))
            sh.transform = CATransform3DMakeRotation(-0.5, 0, 0, 1)
            play(sh, [path([CGPoint(x: p.x - 12, y: p.y + 13), CGPoint(x: p.x + 12, y: p.y + 13)]), kf("opacity", [0, 1, 1, 0], [0, 0.2, 0.8, 1])], 0.6)
            for i in 0..<n(4) {
                let s = R(8...11), a = CGFloat(i) / CGFloat(n(4)) * 2 * .pi, d = R(14...26)
                let pos = CGPoint(x: p.x + cos(a) * d * 0.45, y: p.y + 14 + sin(a) * d)
                let l = shape(FlairShape.sparkle(s), w: s, h: s, fill: .white, stroke: color, lw: 0.6, glow: true, at: pos)
                play(l, [kf("opacity", [0, 1, 0], [0, 0.3, 1]), kf("transform.scale", [0, 1.3, 0.3], [0, 0.35, 1])], Double(R(0.5...0.9)), delay: 0.1 + Double(i) * 0.05)
            }
        default:
            for i in 0..<n(10) {
                let s = R(6...10), a = CGFloat(i) / CGFloat(n(10)) * 2 * .pi
                let l = shape(FlairShape.sparkle(s), w: s, h: s, fill: color, at: base)
                play(l, [path([base, CGPoint(x: p.x + cos(a) * 12, y: base.y + 8 + abs(sin(a)) * 28)]), fade()], 0.9)
            }
        }

        // A signature move per type, on top of the particles: a different shape and a different motion for each, for the buddy's first type.
        guard scale == 1 else { return }
        let ground = CGPoint(x: p.x, y: p.y + 1)
        func grower(_ path: CGPath, w: CGFloat, h: CGFloat, fill: NSColor?, stroke: NSColor? = nil, lw: CGFloat = 1, glow: Bool = false, at pos: CGPoint) -> CAShapeLayer {
            let l = shape(path, w: w, h: h, fill: fill, stroke: stroke, lw: lw, glow: glow, at: pos)
            l.anchorPoint = CGPoint(x: 0.5, y: 0)   // grows from its bottom
            return l
        }
        func ellipse(_ w: CGFloat, _ h: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: 0, y: 0, width: w, height: h), transform: nil) }
        switch t {
        case "fire":   // a crown of tall tongues fanning out of the ground
            for (i, deg) in [-24, -12, 0, 12, 24].enumerated() {
                let w: CGFloat = 12, h: CGFloat = CGFloat(30 - abs(deg) / 3)
                let l = grower(FlairShape.flame(w, h), w: w, h: h, fill: i % 2 == 0 ? NSColor(red: 1, green: 0.55, blue: 0.1, alpha: 1) : NSColor(red: 1, green: 0.85, blue: 0.25, alpha: 1), glow: true, at: ground)
                l.transform = CATransform3DMakeRotation(CGFloat(deg) * .pi / 180 * -1, 0, 0, 1)
                play(l, [kf("transform.scale.y", [0.05, 1.1, 0.9, 1.15, 0.05], [0, 0.25, 0.5, 0.75, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.1, 0.8, 1])], 1.15, delay: Double(abs(deg)) / 400)
            }
        case "water":   // a wave swells, tips over and washes flat, with ripples on the ground
            let w: CGFloat = 22, h: CGFloat = 22
            let crest = CGMutablePath(); crest.move(to: .zero); crest.addCurve(to: CGPoint(x: w * 0.85, y: h), control1: CGPoint(x: w * 0.1, y: h * 0.5), control2: CGPoint(x: w * 0.35, y: h * 1.1))
            crest.addCurve(to: CGPoint(x: w, y: h * 0.45), control1: CGPoint(x: w * 1.1, y: h * 1.05), control2: CGPoint(x: w * 1.1, y: h * 0.7)); crest.addLine(to: CGPoint(x: w, y: 0)); crest.closeSubpath()
            let wv = grower(crest, w: w, h: h, fill: color.withAlphaComponent(0.85), stroke: lighter(color, 0.7), lw: 1.5, at: ground)
            play(wv, [kf("transform.scale.y", [0.05, 1, 1, 0.25], [0, 0.35, 0.6, 1]), kf("transform.scale.x", [0.6, 1, 1.1, 1.4], [0, 0.35, 0.6, 1]), kf("transform.rotation.z", [0, 0, -0.5, -0.1], [0, 0.4, 0.65, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.1, 0.75, 1])], 1.1)
            for k in 0..<2 {
                let r = shape(ellipse(26, 7), w: 40, h: 10, fill: nil, stroke: lighter(color, 0.5), lw: 1.5, at: ground)
                play(r, [kf("transform.scale", [0.2, 1.3]), fade(0.8)], 1.0, delay: 0.3 + Double(k) * 0.15)
            }
        case "electric":   // a lightning strike from the top of the screen down onto the spot
            let H = max(stageFrame.height - p.y, 30) + 6
            let strike = CGMutablePath(); strike.move(to: CGPoint(x: 6, y: H)); var y = H; var x: CGFloat = 6
            while y > 0 { y -= CGFloat.random(in: 5...9); x = 6 + CGFloat.random(in: -6...6); strike.addLine(to: CGPoint(x: x, y: max(y, 0))) }
            let b = shape(strike, w: 12, h: H, fill: nil, stroke: .white, lw: 3, glow: true, at: CGPoint(x: p.x, y: p.y + H / 2))
            b.shadowColor = NSColor(red: 1, green: 0.9, blue: 0.2, alpha: 1).cgColor; b.shadowRadius = 6
            let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1; draw.duration = 0.1
            play(b, [draw, kf("opacity", [0, 1, 0.1, 1, 0.2, 1, 0], [0, 0.05, 0.2, 0.35, 0.5, 0.7, 1])], 0.7, ease: false)
        case "grass":   // vines grow out of the ground and sprout leaves
            for (i, dx) in [CGFloat(-9), 0, 9].enumerated() {
                let h = CGFloat(30 + i % 2 * 8), v = CGMutablePath(); v.move(to: CGPoint(x: 10, y: 0))
                v.addCurve(to: CGPoint(x: 10 + dx * 0.2, y: h), control1: CGPoint(x: 10 + (i == 1 ? -10 : 12), y: h * 0.35), control2: CGPoint(x: 10 + (i == 1 ? 12 : -10), y: h * 0.7))
                let l = shape(v, w: 20, h: h, fill: nil, stroke: darker(color, 0.2), lw: 2.4, at: CGPoint(x: p.x + dx, y: p.y + 1 + h / 2))
                let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1
                play(l, [draw, kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.8, 1])], 1.2, delay: Double(i) * 0.1)
                let lf = shape(FlairShape.leaf(13, 7), w: 13, h: 7, fill: lighter(color, 0.2), stroke: darker(color, 0.4), lw: 0.5, at: CGPoint(x: p.x + dx + dx * 0.2, y: p.y + 1 + h))
                play(lf, [kf("transform.scale", [0, 0, 1.2, 1], [0, 0.35, 0.55, 1]), kf("opacity", [0, 0, 1, 1, 0], [0, 0.35, 0.45, 0.8, 1]), kf("transform.rotation.z", [0, 0, 0.5, 0.3])], 1.2, delay: Double(i) * 0.1)
            }
        case "ice":   // crystal spikes shoot up from the ground
            for (i, dx) in [CGFloat(-12), 0, 12].enumerated() {
                let h = CGFloat(36 - abs(dx) * 0.7), w: CGFloat = 9
                let sp = CGMutablePath(); sp.move(to: .zero); sp.addLine(to: CGPoint(x: w, y: 0)); sp.addLine(to: CGPoint(x: w * 0.55, y: h)); sp.closeSubpath()
                let l = grower(sp, w: w, h: h, fill: i % 2 == 0 ? lighter(color, 0.45) : color, stroke: .white, lw: 1, glow: true, at: CGPoint(x: p.x + dx, y: p.y + 1))
                play(l, [kf("transform.scale.y", [0, 1.1, 1, 1], [0, 0.18, 0.3, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.7, 1])], 1.1, delay: Double(abs(dx)) / 160)
            }
        case "rock":   // a boulder drops in and bounces
            let s: CGFloat = 22, drop = max(stageFrame.height - p.y, 30)
            let l = shape(FlairShape.shard(s), w: s, h: s, fill: darker(color, 0.1), stroke: darker(color, 0.65), lw: 1.5, at: CGPoint(x: p.x, y: p.y + drop))
            play(l, [path([CGPoint(x: p.x, y: p.y + drop), CGPoint(x: p.x, y: p.y + 11), CGPoint(x: p.x + 2, y: p.y + 26), CGPoint(x: p.x + 4, y: p.y + 11)]), kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.8, 1]), kf("transform.rotation.z", [0, 0.3, 0.5, 0.6])], 1.0, ease: false)
        case "ground":   // dirt pillars heave up and sink
            for (i, dx) in [CGFloat(-12), 0, 12].enumerated() {
                let w: CGFloat = 10, h = CGFloat(18 + (i % 2) * 8)
                let pil = CGMutablePath(); pil.move(to: .zero); pil.addLine(to: CGPoint(x: w, y: 0)); pil.addLine(to: CGPoint(x: w * 0.85, y: h)); pil.addLine(to: CGPoint(x: w * 0.15, y: h)); pil.closeSubpath()
                let l = grower(pil, w: w, h: h, fill: i % 2 == 0 ? color : darker(color, 0.25), stroke: darker(color, 0.6), lw: 1, at: CGPoint(x: p.x + dx, y: p.y + 1))
                play(l, [kf("transform.scale.y", [0, 1.15, 1, 0], [0, 0.2, 0.6, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.85, 1])], 1.0, delay: Double(i) * 0.06)
            }
        case "normal":   // one big star with rays
            let s: CGFloat = 26
            let st = shape(FlairShape.sparkle(s), w: s, h: s, fill: .white, stroke: color, lw: 1.2, glow: true, at: CGPoint(x: p.x, y: p.y + 14))
            play(st, [kf("transform.scale", [0, 1.4, 1.1, 0], [0, 0.3, 0.65, 1]), kf("transform.rotation.z", [0, 0.8]), fade()], 0.8)
        case "fighting":   // shock lines racing out sideways along the ground
            for dir in [CGFloat(-1), 1] {
                for k in 0..<2 {
                    let l = shape(CGPath(rect: CGRect(x: 0, y: 0, width: 20, height: 2.4), transform: nil), w: 20, h: 2.4, fill: k == 0 ? .white : color, glow: true, at: CGPoint(x: p.x, y: p.y + 4 + CGFloat(k) * 6))
                    play(l, [path([CGPoint(x: p.x + dir * 6, y: p.y + 4 + CGFloat(k) * 6), CGPoint(x: p.x + dir * 24, y: p.y + 4 + CGFloat(k) * 6)]), fade(), kf("transform.scale.x", [0.5, 1.6])], 0.5, delay: Double(k) * 0.05)
                }
            }
        case "dragon":   // a glowing serpent curls up around the buddy
            let sp = CGMutablePath(); sp.move(to: CGPoint(x: 6, y: 0))
            sp.addCurve(to: CGPoint(x: 34, y: 16), control1: CGPoint(x: 40, y: -4), control2: CGPoint(x: -4, y: 12)); sp.addCurve(to: CGPoint(x: 20, y: 42), control1: CGPoint(x: 62, y: 20), control2: CGPoint(x: 40, y: 44))
            let l = shape(sp, w: 60, h: 44, fill: nil, stroke: color, lw: 4.5, glow: true, at: CGPoint(x: p.x, y: p.y + 24))
            let head = shape(FlairShape.diamond(9, 12), w: 9, h: 12, fill: NSColor(red: 1, green: 0.8, blue: 0.3, alpha: 1), glow: true, at: CGPoint(x: p.x - 5, y: p.y + 46))
            l.transform = CATransform3DMakeScale(0.5, 1, 1)
            let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1
            let chase = CABasicAnimation(keyPath: "strokeStart"); chase.fromValue = 0; chase.toValue = 1; chase.beginTime = 0.45; chase.duration = 0.55; chase.fillMode = .backwards
            play(l, [draw, chase, kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.85, 1])], 1.0, ease: false)
            play(head, [kf("opacity", [0, 1, 1, 0], [0, 0.4, 0.55, 1]), kf("transform.scale", [0, 1.3, 0.3], [0, 0.5, 1])], 1.0)
        case "psychic":   // a glowing eye opens above the buddy
            let w: CGFloat = 30, h: CGFloat = 14
            let eye = CGMutablePath(); eye.move(to: CGPoint(x: 0, y: h / 2)); eye.addQuadCurve(to: CGPoint(x: w, y: h / 2), control: CGPoint(x: w / 2, y: h * 1.6)); eye.addQuadCurve(to: CGPoint(x: 0, y: h / 2), control: CGPoint(x: w / 2, y: -h * 0.6))
            let e = shape(eye, w: w, h: h, fill: NSColor.white.withAlphaComponent(0.9), stroke: color, lw: 2, glow: true, at: CGPoint(x: p.x, y: p.y + 30))
            let pu = shape(ellipse(8, 8), w: 8, h: 8, fill: color, glow: true, at: CGPoint(x: p.x, y: p.y + 30))
            play(e, [kf("transform.scale.y", [0, 1.1, 1, 0], [0, 0.25, 0.7, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.85, 1])], 1.0)
            play(pu, [kf("transform.scale", [0, 1, 1.4, 0], [0, 0.3, 0.6, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.1, 0.85, 1])], 1.0)
        case "fairy":   // hearts float up
            for (i, dx) in [CGFloat(-7), 1, 8].enumerated() {
                let s: CGFloat = CGFloat(10 + i)
                let hp = CGMutablePath(); hp.move(to: CGPoint(x: s * 0.5, y: 0))
                hp.addCurve(to: CGPoint(x: 0, y: s * 0.68), control1: CGPoint(x: s * 0.25, y: s * 0.2), control2: CGPoint(x: 0, y: s * 0.42)); hp.addCurve(to: CGPoint(x: s * 0.5, y: s * 0.7), control1: CGPoint(x: 0, y: s * 1.0), control2: CGPoint(x: s * 0.45, y: s * 1.0))
                hp.addCurve(to: CGPoint(x: s, y: s * 0.68), control1: CGPoint(x: s * 0.55, y: s * 1.0), control2: CGPoint(x: s, y: s * 1.0)); hp.addCurve(to: CGPoint(x: s * 0.5, y: 0), control1: CGPoint(x: s, y: s * 0.42), control2: CGPoint(x: s * 0.75, y: s * 0.2))
                let l = shape(hp, w: s, h: s, fill: lighter(color, 0.3), stroke: .white, lw: 0.8, glow: true, at: CGPoint(x: p.x + dx, y: p.y + 6))
                play(l, [path([CGPoint(x: p.x + dx, y: p.y + 6), CGPoint(x: p.x + dx + 3, y: p.y + 24), CGPoint(x: p.x + dx - 2, y: p.y + 44)]), fade(), kf("transform.scale", [0.2, 1.2, 1], [0, 0.3, 1])], 1.3, delay: Double(i) * 0.15, ease: false)
            }
        case "ghost":   // three spirit flames circle the spot
            for i in 0..<3 {
                let w: CGFloat = 9, h: CGFloat = 14, a0 = CGFloat(i) / 3 * 2 * .pi
                let l = shape(FlairShape.flame(w, h), w: w, h: h, fill: i == 0 ? lighter(color, 0.4) : color, glow: true, at: ground)
                var pts: [CGPoint] = []
                for q in 0...10 { let f = CGFloat(q) / 10; let a = a0 + f * 7; pts.append(CGPoint(x: p.x + cos(a) * (13 - 3 * f), y: p.y + 14 + sin(a) * 5 + f * 16)) }
                play(l, [path(pts), kf("opacity", [0, 1, 1, 0], [0, 0.1, 0.8, 1])], 1.3, ease: false)
            }
        case "dark":   // a black vortex opens and collapses
            let v = shape(ellipse(24, 16), w: 24, h: 16, fill: NSColor(red: 0.04, green: 0.0, blue: 0.1, alpha: 0.95), stroke: color, lw: 2, glow: true, at: CGPoint(x: p.x, y: p.y + 8))
            play(v, [kf("transform.scale", [0, 1.1, 1, 0], [0, 0.3, 0.65, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.1, 0.85, 1])], 1.1)
        case "poison":   // a toxic puddle spreads
            let pd = shape(ellipse(28, 8), w: 28, h: 8, fill: color.withAlphaComponent(0.6), stroke: lighter(color, 0.4), lw: 1.5, at: CGPoint(x: p.x, y: p.y + 3))
            play(pd, [kf("transform.scale", [0, 1, 1.05, 0.8], [0, 0.35, 0.8, 1]), kf("opacity", [0, 1, 1, 0], [0, 0.1, 0.75, 1])], 1.4)
        case "steel":   // an X-shaped slash
            for k in 0..<2 {
                let sl = CGMutablePath(); sl.move(to: CGPoint(x: k == 0 ? 0 : 36, y: 36)); sl.addLine(to: CGPoint(x: k == 0 ? 36 : 0, y: 0))
                let l = shape(sl, w: 36, h: 36, fill: nil, stroke: .white, lw: 3, glow: true, at: CGPoint(x: p.x, y: p.y + 18))
                l.transform = CATransform3DMakeScale(0.55, 1, 1)
                let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1; draw.duration = 0.1
                play(l, [draw, kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.6, 1])], 0.6, delay: Double(k) * 0.12, ease: false)
            }
        case "flying":   // a little tornado: stacked rings that sway and rise
            for k in 0..<5 {
                let w = CGFloat(8 + k * 3)
                let l = shape(ellipse(w, 5), w: w, h: 5, fill: nil, stroke: .white, lw: 1.5, at: CGPoint(x: p.x, y: p.y + 4 + CGFloat(k) * 8))
                play(l, [kf("transform.scale.x", [0.6, 1.2, 0.7, 1.1, 0.8]), kf("position.x", [p.x - 4, p.x + 4, p.x - 3, p.x + 3, p.x]), fade(0.9)], 1.2, delay: Double(k) * 0.07, ease: false)
            }
        case "bug":   // a spider web is spun
            let web = CGMutablePath(), c = CGPoint(x: 22, y: 22)
            for i in 0..<8 { let a = CGFloat(i) / 8 * 2 * .pi; web.move(to: c); web.addLine(to: CGPoint(x: c.x + cos(a) * 21, y: c.y + sin(a) * 21)) }
            for r in [CGFloat(8), 14, 20] { for i in 0..<8 { let a = CGFloat(i) / 8 * 2 * .pi, pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r); if i == 0 { web.move(to: pt) } else { web.addLine(to: pt) } }; web.closeSubpath() }
            let l = shape(web, w: 44, h: 44, fill: nil, stroke: NSColor.white.withAlphaComponent(0.95), lw: 1, at: CGPoint(x: p.x, y: p.y + 22))
            l.transform = CATransform3DMakeScale(0.6, 0.8, 1)
            let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1
            play(l, [draw, kf("opacity", [0, 1, 1, 0], [0, 0.05, 0.75, 1])], 1.3, ease: false)
        default: break
        }
    }

#if SELFTEST
    /// Plays the flair of every type in turn at the middle of the bar and reports the layer count while it runs and after it is gone.
    func selfTestFlair(done: @escaping (String) -> Void) {
        let all = ["fire", "water", "electric", "grass", "ice", "fighting", "poison", "ground", "flying", "psychic", "bug", "rock", "ghost", "dragon", "dark", "steel", "fairy", "normal", "unknown"]
        let before = stageLayer?.sublayers?.count ?? 0
        for t in all { typeFlair([t, "fire"], at: CGPoint(x: 300, y: 8)) }
        let during = stageLayer?.sublayers?.count ?? 0
        DispatchQueue.main.asyncAfter(owner: "Walker:2278", deadline: .now() + 3) { [weak self] in
            done("types=\(all.count) before=\(before) during=\(during) after=\(self?.stageLayer?.sublayers?.count ?? -1)")
        }
    }
#endif

    /// Pokéball recall, the release played backwards: the buddy flashes and shrinks into a ball where it stands, the ball rolls for a second
    /// (mostly toward the menu bar icon), is thrown back into the icon at `screenPoint` and vanishes there, then the buddy hides (or, when
    /// swapping, `done` runs and the next one is thrown out).
    func recall(to screenPoint: NSPoint, wobble withWobble: Bool = true, then done: (() -> Void)? = nil) {   // swapping buddies skips the wobble to stay quick
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        guard window.isVisible, !reduceMotion else { hide(); return }   // a sleeper is recalled lying down, one in the notch bed from the notch's edge
        if transitioning {   // another recall / release is still running (despawn, spawn, despawn in a hurry): stop it and recall from where the buddy is
            let seen = spriteLayer.presentation()
            if let x = seen?.position.x, (seen?.opacity ?? 0) > 0.05, lastKnownX == nil || barWidth > 0 { lastKnownX = max(x - sprite.size.width / 2, 0) }
            cancelTransition()
            layout()
        }
        if done == nil, currentPosition() == nil, !asleep, !inBed, lastKnownX == nil, spriteLayer.animationKeys()?.isEmpty ?? true { hide(); return }   // nobody stands anywhere: no ball out of nothing
        flushStats()
        let timelineX = currentPosition()?.x   // the walk's own idea of where the buddy stands, read before the walk is dropped
        walkID += 1
        walk = nil
        generation += 1
        let g = generation
        transitioning = true
        pendingBadge = nil
        watchTransition(g, after: 7)
        if asleep {   // the breathing and the z's stop; the sleeper shrinks into the ball like any other
            for k in ["breathe", "lie", "lieDrop"] { spriteLayer.removeAnimation(forKey: k) }
            zzz?.removeFromSuperlayer(); zzz = nil
        }

        var from = spriteLayer.presentation()?.position ?? spriteLayer.position
        if let tx = timelineX, !inBed, !asleep || spriteLayer.animation(forKey: "walk") != nil { from.x = tx }
        else if timelineX == nil, !inBed, !asleep, spriteLayer.animationKeys()?.isEmpty ?? true, let lx = lastKnownX { from.x = lx + sprite.size.width / 2 }   // no walk and no animation: the layer sits at 0, the buddy does not   // never form the ball at the bar's left end because a layer was momentarily reset
        let tf = spriteLayer.presentation()?.transform ?? spriteLayer.transform
        let to = local(screenPoint)
        // Every bubble goes at once: nothing floats where the buddy was (after reading where the buddy is: clearing the walk's layers moves it).
        clearPauseBubbles(); clearMusic(); clearClaude(); clearBuild(); clearFocus(); clearAxis()
        badge?.removeFromSuperlayer(); badge = nil
        sample?.removeFromSuperlayer(); sample = nil
        let r: CGFloat = 8, floorY = r
        let small = CATransform3DScale(tf, 0.05, 0.05, 1)
        let lo = r + 4, hi = max(barWidth - r - 4, lo)
        var formX = from.x
        if inBed, let n = notchSpan() { formX = bedLeft ? n.l : n.r }              // out of the notch's edge, where the sleeper's z's come from
        let start = CGPoint(x: min(max(formX, lo), hi), y: floorY)                // where the ball forms
        let toward: CGFloat = to.x >= start.x ? 1 : -1                             // the way to the icon
        let rest = start.x   // no roll on the way out: the ball goes straight back
        let apex = min(max(to.y + 16, floorY + 4), max(stageFrame.height - r - 1, floorY + 4))
        removeWalkAnimations()

        let tShrink: Double = 0.5, tRoll: Double = withWobble ? 1.0 : 0, tThrow: Double = 0, tVanish: Double = 0.18   // the ball closes where the buddy stood: it is not thrown anywhere
        txBegin()
        CATransaction.setDisableActions(true)
        if let sh = shadowLayer {   // the shadow fades out over the first 0.2 s of the shrink; the next walk fades it back in
            let was = sh.presentation()?.opacity ?? sh.opacity
            sh.removeAnimation(forKey: "shadowIn"); sh.removeAnimation(forKey: "shadowOut")
            sh.opacity = 0
            if was > 0 { let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = was; o.toValue = 0; o.duration = 0.2; sh.add(o, forKey: "shadowOut") }
        }
        spriteLayer.position = start
        spriteLayer.transform = small
        spriteLayer.shadowColor = NSColor.white.cgColor
        spriteLayer.shadowRadius = 6
        spriteLayer.shadowOffset = .zero
        spriteLayer.shadowOpacity = 0
        spriteLayer.opacity = 0
        txCommit()

        let move = CABasicAnimation(keyPath: "position"); move.fromValue = from; move.toValue = start
        let shrink = CABasicAnimation(keyPath: "transform"); shrink.fromValue = tf; shrink.toValue = small
        let blink = CAKeyframeAnimation(keyPath: "opacity"); blink.values = [1, 0.25, 1, 0.3, 1, 0.4, 1, 0]; blink.keyTimes = [0, 0.15, 0.28, 0.4, 0.55, 0.7, 0.85, 1]
        let flash = CAKeyframeAnimation(keyPath: "shadowOpacity"); flash.values = [0, 1, 0.2, 1, 0.3, 1]; flash.keyTimes = [0, 0.2, 0.4, 0.6, 0.8, 1]
        let group = CAAnimationGroup()
        group.animations = [move, shrink, blink, flash]
        group.duration = tShrink
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)

        // The ball forms as the buddy vanishes, rolls, then flies back into the icon.
        let ball = CALayer(); ball.name = "ball"
        ball.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
        ball.contents = BallLogo.variant(ballKindProvider?() ?? .poke) ?? BallLogo.color
        ball.magnificationFilter = .nearest; ball.minificationFilter = .nearest
        ball.contentsScale = window.backingScaleFactor
        txBegin(); CATransaction.setDisableActions(true)
        ball.position = start; ball.opacity = 0
        (spriteLayer.superlayer ?? stageLayer)?.addSublayer(ball)
        txCommit()

        let t1 = tShrink * 0.8, t2 = t1 + tRoll, t3 = t2 + tThrow, total = t3 + tVanish
        // Catch wobble: it rocks three times, then clicks shut.
        let wobble = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wobble.values = [0, -0.45, 0.45, 0, 0, -0.45, 0.45, 0, 0, -0.35, 0.35, 0]
        wobble.keyTimes = [0, 0.07, 0.17, 0.24, 0.32, 0.39, 0.49, 0.56, 0.64, 0.71, 0.81, 0.88]
        wobble.beginTime = t1; wobble.duration = tRoll
        let arc = CGMutablePath()
        arc.move(to: CGPoint(x: rest, y: floorY))
        arc.addQuadCurve(to: to, control: CGPoint(x: (rest + to.x) / 2, y: 2 * apex - (floorY + to.y) / 2))
        let fly = CAKeyframeAnimation(keyPath: "position"); fly.path = arc; fly.beginTime = t2; fly.duration = tThrow
        fly.timingFunction = CAMediaTimingFunction(name: .linear)
        let spinFly = CABasicAnimation(keyPath: "transform.rotation.z"); spinFly.fromValue = 0; spinFly.toValue = -toward * 3 * CGFloat.pi
        spinFly.beginTime = t2; spinFly.duration = tThrow
        let vanish = CAKeyframeAnimation(keyPath: "transform.scale"); vanish.values = [1, 1.3, 0.2]; vanish.keyTimes = [0, 0.4, 1]
        vanish.beginTime = t3; vanish.duration = tVanish
        let vis = CAKeyframeAnimation(keyPath: "opacity"); vis.values = [0, 0, 1, 1, 0]
        vis.keyTimes = [0, NSNumber(value: (tShrink * 0.6) / total), NSNumber(value: t1 / total), NSNumber(value: t3 / total), 1]; vis.duration = total
        let ballGroup = CAAnimationGroup()
        ballGroup.animations = (withWobble ? [wobble] : []) + [vanish, vis]
        for a in ballGroup.animations ?? [] { a.fillMode = .forwards }
        ballGroup.duration = total
        ballGroup.fillMode = .backwards   // the ball's model stays at opacity 0: removed with the group, it can never linger

        if withWobble {
            DispatchQueue.main.asyncAfter(owner: "Walker:2393", deadline: .now() + t1 + tRoll * 0.9) { [weak self] in   // the click
                guard let self, g == self.generation else { return }
                self.spark(at: start)
            }
        }
        txBegin()
        CATransaction.setCompletionBlock { [weak self] in
            ball.removeFromSuperlayer()
            guard let self, g == self.generation else { return }
            self.pop(at: start)
            DispatchQueue.main.asyncAfter(owner: "Walker:2403", deadline: .now() + 0.3) { [weak self] in
                guard let self, g == self.generation else { return }
                if let done {   // swapping sprites: stay visible and carry on
                    // One commit: the swap's `apply` / `layout` and the next release's start state reach the screen together, so the new buddy
                    // never shows at full size or at the old spot between the two.
                    txBegin(); CATransaction.setDisableActions(true)
                    self.transitioning = false
                    self.resetSpriteLayer()
                    self.currentWidth = -1
                    self.lastFrame = .null
                    done()
                    txCommit()
                    #if SELFTEST
                    self.diagnose("recall-swap")
                    #endif
                } else {
                    self.hide()   // clears the transition
                }
            }
        }
        spriteLayer.add(group, forKey: "recall")
        ball.add(ballGroup, forKey: "back")
        txCommit()
    }

    /// "Go, X!": the current sprite is recalled into the pokeball, `apply` switches the sprite, and the new one is thrown out.
    func swap(ball: NSPoint, apply: @escaping () -> Void) {
        guard window.isVisible, !transitioning, !inBed, !reduceMotion else { apply(); layout(); return }
        recall(to: ball, wobble: false) { [weak self] in
            guard let self else { return }
            apply()
            self.layout()
            self.release(from: ball)
        }
    }

    /// Pokéball release: a ball is thrown out of the menu bar icon at `screenPoint` (mostly to the left, a slightly different distance every
    /// time), rolls a moment (mostly the way it was thrown), pops open, and the buddy appears there, flashing as it grows from tiny to full size,
    /// then starts walking from that spot. Everything is Core Animation on the render server; nothing runs per frame.
    func release(from screenPoint: NSPoint) {
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        // A buddy that was asleep when it went into the ball comes out AWAKE (and may doze off again a few seconds later: `sleepHoldUntil`).
        guard window.isVisible, !transitioning, !reduceMotion else { return }
        let now = CACurrentMediaTime()   // ONE clock reading: the ball, the buddy and the shadow are timed against it
        flushStats()
        walkID += 1
        walk = nil
        generation += 1
        let g = generation
        transitioning = true
        pendingBadge = nil
        clearPauseBubbles(); clearMusic(); clearClaude(); clearBuild(); clearFocus(); clearAxis()   // no bubble hangs where the buddy last stood while the ball rolls elsewhere
        badge?.removeFromSuperlayer(); badge = nil
        sample?.removeFromSuperlayer(); sample = nil
        watchTransition(g, after: 6)
        wakeForSpawn()

        let sw = sprite.size.width, sh = sprite.size.height
        let from = local(screenPoint)
        let r: CGFloat = 8                                            // the ball's radius
        let lo = sw / 2 + r + 4, hi = max(barWidth - sw / 2 - r - 4, lo)
        let rollLen = CGFloat.random(in: 50...110)                    // it rolls for a second or so, slowing down
        var dirT: CGFloat = Double.random(in: 0..<1) < 0.68 ? -1 : 1   // thrown mostly to the left
        var land: CGFloat, rest: CGFloat
        // Always rolls the way it flew: if there is no room that way, it is thrown the other way.
        if dirT > 0, hi - from.x < rollLen + 40 { dirT = -1 }
        if dirT < 0, from.x - lo < rollLen + 40 { dirT = 1 }
        let throwLen = CGFloat.random(in: 120...230)              // how far varies a little
        land = min(max(from.x + dirT * throwLen, lo + (dirT < 0 ? rollLen : 0)), hi - (dirT > 0 ? rollLen : 0))
        rest = land + dirT * rollLen
        let dirR = dirT
        let floorY = r
        let apex = min(max(from.y + 16, floorY + 4), max(stageFrame.height - r - 1, floorY + 4))

        let x0 = rest - sw / 2
        lastKnownX = x0
        let dest = CGPoint(x: rest, y: sh / 2)
        let dir: CGFloat = flipped ? -1 : 1
        let restTransform = CATransform3DMakeScale(dir, 1, 1)
        let finalOpacity: Float = 1
        removeWalkAnimations()
        txBegin()
        CATransaction.setDisableActions(true)
        // The MODEL is the END state (what the walk starts from); the tiny, invisible start lives only in the animation (fillMode .both), so when the
        // group ends there is no gap and no flash of a hidden or tiny buddy.
        spriteLayer.position = dest
        spriteLayer.transform = restTransform
        spriteLayer.opacity = finalOpacity
        spriteLayer.isHidden = false   // it was held hidden while the throw-out was queued; the release group keeps it invisible until the ball opens
        shadowLayer?.removeAnimation(forKey: "shadowIn"); shadowLayer?.removeAnimation(forKey: "shadowOut")
        placeShadow(sw: sw, follow: nil, staticX: rest)   // under the spot where it lands (it used to fade in wherever the last walk left it: a ghost at the bar's far left)
        shadowLayer?.opacity = 0   // the shadow is hidden while the ball rolls and fades in over the last part of the grow
        spriteLayer.shadowColor = NSColor.white.cgColor   // a white flash while it appears
        spriteLayer.shadowRadius = 6
        spriteLayer.shadowOffset = .zero
        spriteLayer.shadowOpacity = 0
        txCommit()

        // The ball.
        let ball = CALayer(); ball.name = "ball"
        ball.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
        ball.contents = BallLogo.variant(ballKindProvider?() ?? .poke) ?? BallLogo.color
        ball.magnificationFilter = .nearest; ball.minificationFilter = .nearest
        ball.contentsScale = window.backingScaleFactor
        txBegin(); CATransaction.setDisableActions(true)
        ball.position = CGPoint(x: rest, y: floorY); ball.opacity = 0
        (spriteLayer.superlayer ?? stageLayer)?.addSublayer(ball)
        txCommit()

        let tThrow: Double = 0.30, tRoll: Double = 1.16, tOpen: Double = 0.10
        let arc = CGMutablePath()
        arc.move(to: from)
        arc.addQuadCurve(to: CGPoint(x: land, y: floorY), control: CGPoint(x: (from.x + land) / 2, y: 2 * apex - (from.y + floorY) / 2))
        let fly = CAKeyframeAnimation(keyPath: "position"); fly.path = arc; fly.duration = tThrow
        fly.timingFunction = CAMediaTimingFunction(name: .linear)
        let roll = CABasicAnimation(keyPath: "position"); roll.fromValue = CGPoint(x: land, y: floorY); roll.toValue = CGPoint(x: rest, y: floorY)
        roll.beginTime = tThrow; roll.duration = tRoll; roll.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let spin1 = CABasicAnimation(keyPath: "transform.rotation.z"); spin1.fromValue = 0; spin1.toValue = -dirT * 3 * CGFloat.pi; spin1.duration = tThrow
        let spin2 = CABasicAnimation(keyPath: "transform.rotation.z"); spin2.fromValue = -dirT * 3 * CGFloat.pi; spin2.toValue = -dirT * 3 * CGFloat.pi - dirR * rollLen / r
        spin2.beginTime = tThrow; spin2.duration = tRoll; spin2.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let open = CAKeyframeAnimation(keyPath: "transform.scale"); open.values = [1, 1.35, 0.2]; open.keyTimes = [0, 0.5, 1]
        open.beginTime = tThrow + tRoll; open.duration = tOpen
        let show = CAKeyframeAnimation(keyPath: "opacity"); show.values = [0, 1, 1, 0]
        let ballTotal: Double = tThrow + tRoll + tOpen
        let openAt: NSNumber = NSNumber(value: (tThrow + tRoll) / ballTotal)
        show.keyTimes = [0, 0.03, openAt, 1]; show.duration = ballTotal
        let ballGroup = CAAnimationGroup()
        ballGroup.beginTime = now
        ballGroup.animations = [fly, roll, spin1, spin2, open, show]
        for a in ballGroup.animations ?? [] { a.fillMode = .forwards }   // never .backwards: a later leg would overwrite the earlier ones before it starts
        ballGroup.duration = tThrow + tRoll + tOpen
        ballGroup.fillMode = .backwards   // hidden (model opacity 0) before and after: removed with the group, it can never linger or show its start state
        ball.add(ballGroup, forKey: "throw")

        // The buddy appears where the ball opened: flashing, tiny to full size.
        let t0 = tThrow + tRoll + tOpen * 0.6
        let grow = CAKeyframeAnimation(keyPath: "transform")
        grow.values = [CATransform3DScale(restTransform, 0.05, 0.05, 1), CATransform3DScale(restTransform, 0.55, 0.55, 1), CATransform3DScale(restTransform, 1.12, 1.12, 1), restTransform].map { NSValue(caTransform3D: $0) }
        grow.keyTimes = [0, 0.4, 0.8, 1]
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [0, 1, 0.2, 1, 0.25, 1, 0.4, 1, 1].map { $0 * finalOpacity }; blink.keyTimes = [0, 0.1, 0.2, 0.32, 0.44, 0.56, 0.68, 0.8, 1]
        let flash = CAKeyframeAnimation(keyPath: "shadowOpacity"); flash.values = [1, 0.2, 1, 0.2, 1, 0.1, 0.6, 0]; flash.keyTimes = [0, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1]
        let group = CAAnimationGroup()
        group.animations = [grow, blink, flash]
        group.duration = 0.55
        group.beginTime = now + t0
        // A pack with Rotate art spins as it grows out of the ball: the walk picture is hidden for the spin and a child layer plays Rotate twice (two full turns), retimed to
        // fill the grow (two full turns, 0.9 to 1.8 s). The child has the Rotate art's own size and stand height, so the feet stay on the ground. All render server.
        if extraNames.contains("Rotate"), let rot = extraLoader?("Rotate"), rot.frames.count > 1, rot.frames.count == rot.delays.count {
            let natural = rot.delays.reduce(0) { $0 + max($1, 0.04) } / max(animationRate, 0.1)
            if natural > 0.1 {
                let spins = 2.0   // two full turns while it grows
                let d = min(max(natural * spins, 0.9), 1.8)
                group.duration = d
                let m = metricsProvider?("x:Rotate")
                let spin = CALayer(); spin.name = "spin"
                spin.bounds = CGRect(x: 0, y: 0, width: rot.layerWidth ?? rot.size.width, height: rot.size.height)   // a shifted or edited Rotate is drawn on a wider canvas: the layer must match it or the spin is squeezed
                spin.position = CGPoint(x: spriteLayer.bounds.width / 2, y: ((m?.offset ?? spriteOffset) - spriteOffset) + rot.size.height / 2)
                if dirR < 0 { spin.transform = CATransform3DMakeScale(-1, 1, 1) }   // heading left: mirrored, like the walk (the sprite layer already carries the buddy's own flip)
                spin.contentsGravity = .resize; spin.magnificationFilter = .nearest; spin.minificationFilter = .nearest
                spin.contentsScale = rot.pixelScale
                spin.contents = rot.frames[0]
                var times: [NSNumber] = [], acc = 0.0
                for dl in rot.delays { times.append(NSNumber(value: acc / (natural * max(animationRate, 0.1)))); acc += max(dl, 0.04) }
                let frames = CAKeyframeAnimation(keyPath: "contents")
                frames.values = rot.frames; frames.keyTimes = times; frames.calculationMode = .discrete
                frames.duration = d / spins; frames.repeatCount = Float(spins); frames.beginTime = group.beginTime; frames.fillMode = .both; frames.isRemovedOnCompletion = false
                spin.add(frames, forKey: "rotate")
                // The walk picture underneath is hidden while the spin plays (an empty picture on the group's own timeline).
                let hide = CAKeyframeAnimation(keyPath: "contents"); hide.values = [Self.clearPicture, Self.clearPicture]; hide.keyTimes = [0, 1]; hide.calculationMode = .discrete
                group.animations = [grow, blink, flash, hide]
                spriteLayer.addSublayer(spin)
            }
        }
        group.fillMode = .both
        DispatchQueue.main.asyncAfter(owner: "Walker:2578", deadline: .now() + t0) { [weak self] in
            guard let self, g == self.generation else { return }
            self.pop(at: CGPoint(x: rest, y: floorY))
            self.typeFlair(self.typesProvider?() ?? [], at: CGPoint(x: rest, y: floorY))
        }
        // The shadow comes back during the last quarter second of the grow (one animation on the shadow layer, no timer).
        if let sh = shadowLayer, groundShadow {
            let fadeIn = CABasicAnimation(keyPath: "opacity"); fadeIn.fromValue = 0; fadeIn.toValue = 1
            fadeIn.duration = 0.25; fadeIn.beginTime = now + t0 + group.duration - 0.25
            fadeIn.fillMode = .both; fadeIn.isRemovedOnCompletion = false
            sh.add(fadeIn, forKey: "shadowIn")
        }
        txBegin()
        CATransaction.setCompletionBlock { [weak self] in
            ball.removeFromSuperlayer()
            guard let self, g == self.generation else { return }
            // The hand-over in ONE transaction with actions off: the release group, the spin layer and the shadow fade go, the art and the shadow are
            // restored and the walk starts from the pose the spawn ended in. Nothing between them reaches the screen.
            txBegin(); CATransaction.setDisableActions(true)
            self.transitioning = false
            self.resetSpriteLayer()
            self.holdSleep(seconds: 3)   // awake for a few seconds before it may doze off
            self.startWalk(width: self.barWidth, resume: (x0, dirR > 0))   // it sets off the way the ball was rolling
            txCommit()
            #if SELFTEST
            self.diagnose("release")
            #endif
        }
        spriteLayer.add(group, forKey: "release")
        txCommit()
        if window.alphaValue < 1 {   // the ball is still invisible for its first 50 ms, so the wait costs nothing
            DispatchQueue.main.asyncAfter(owner: "Walker:2609", deadline: .now() + 0.08) { [weak self] in self?.window.alphaValue = 1 }
        }
    }

    /// Throws the buddy out now, or queues the throw (the window is not up yet, e.g. the bar is hidden for a moment): it must never be lost.
    func spawn(from p: NSPoint) {
        if window.isVisible, !transitioning, !reduceMotion { spawnPending = false; release(from: p); return }
        if reduceMotion { return }   // no effect: the ordinary layout shows it
        spawnPending = true
        DispatchQueue.main.asyncAfter(owner: "Walker:2618", deadline: .now() + 4) { [weak self] in self?.spawnPending = false; self?.window.alphaValue = 1 }
        trySpawn()
    }

    /// A spawn waiting for the buddy to be on screen (after the Mac unlocks the bar comes back a moment later).
#if SELFTEST
    var spawnPending = false { didSet { WWLog.flag("spawnPending", oldValue, spawnPending) } }
#else
    var spawnPending = false
#endif
    /// Called the moment the buddy is switched on, BEFORE anything can lay the bar out: the window must not show the buddy in its old pose for a frame
    /// ahead of the ball (`layout` keeps it invisible while a throw-out is pending). `spawn` / `release` take it from there; it lapses after 4 s.
    func expectSpawn() {
        guard !reduceMotion else { return }
        spawnPending = true
        DispatchQueue.main.asyncAfter(owner: "Walker:2633", deadline: .now() + 4) { [weak self] in self?.spawnPending = false; self?.window.alphaValue = 1 }
    }
    var ballProvider: (() -> NSPoint?)?
    func trySpawn() {
        guard spawnPending else { return }
        guard window.isVisible, !asleep, !transitioning, let p = ballProvider?() else { return }
        spawnPending = false
        release(from: p)
    }

    /// Menu opened: the sprite hops and a "!" badge pops up, the way a Pokémon notices you. Reuses the sprite as it is,
    /// so it works with any GIF (no extra art).
    func notice() {
        guard window.isVisible, !transitioning, !asleep, !napTransition, !reduceMotion else { return }   // one-shot: shows over Claude, Focus and music, which resume right after
        hop(6, duration: 0.3)
        puffBadge()
    }

    /// A one-shot reaction: a small hop and a speech bubble with `image` (heart, "?", "…") above the sprite.
    /// One-shot bubbles are brief, so they always show, whatever else is going on (Claude, Focus, music): the longer-lived
    /// bubble steps aside for the moment (`puffBadge`) and comes back.
    func emote(_ art: BubbleArt?, delay: Double = 0, duration: Double = 1, tier: BubbleTier = .normal) {
        guard window.isVisible, !asleep, !reduceMotion, delay > 0 || !transitioning else { return }   // a delayed one may start during a release
        guard admit(tier, delay: delay, duration: duration) else { return }   // a rejected bubble does not hop either
        if delay == 0 { hop(5, duration: 0.28) }
        announce(art?.tag, tier, after: delay)
        puffBadge(art, delay: delay, duration: duration)
    }

    /// Being petted: the pack's own "LookUp" (or "Nod") animation with a heart over it; buddies with neither get the usual hop and heart.
    func pet(heart: BubbleArt?) {
        guard window.isVisible, !asleep, !reduceMotion, !transitioning else { return }
        if gesture(["LookUp", "Nod"]) { puffBadge(heart, delay: 0.15, duration: 1.5) } else { emote(heart, duration: 1.5) }
    }

    /// The one funnel for sound: told when a bubble appears (after its delay), with what it means and how loud it is. `AppDelegate.bubbleShown` decides.
    var onBubble: ((String?, BubbleTier) -> Void)?
    func announce(_ tag: String?, _ tier: BubbleTier, after delay: Double) {
        guard let onBubble else { return }
        if delay > 0 { DispatchQueue.main.asyncAfter(owner: "Walker:2672", deadline: .now() + delay) { onBubble(tag, tier) } } else { onBubble(tag, tier) }
    }

    private var badgeTier: BubbleTier = .quiet
    private var badgeEnd: CFTimeInterval = 0
    private var lastLoudAt: CFTimeInterval = 0

    /// The tier rules for one-shot bubbles (see `BubbleTier`).
    private func admit(_ tier: BubbleTier, delay: Double, duration: Double) -> Bool {
        let now = CACurrentMediaTime()
        if now < badgeEnd, tier < badgeTier { return false }
        if tier == .quiet, now - lastLoudAt < 1 { return false }
        if tier >= .normal { lastLoudAt = now }
        badgeTier = tier
        badgeEnd = now + delay + duration
        return true
    }

    // MARK: The pack's own gestures
#if SELFTEST
    private var gestureToken = 0 { didSet { WWLog.flag("gestureToken", oldValue, gestureToken) } }
#else
    private var gestureToken = 0
#endif
    private var gestureSeconds = 0.0          // how long the last gesture plays
    private var doneJumped = false   // Claude's finishing jump already played for this finish
    /// Plays one of the pack's own animations (`Hop` for a jump, ...) `times` over in place of a made-up movement; false when the buddy has
    /// none (the caller then falls back to the synthetic animation). The walk carries on underneath; afterwards the usual art returns.
    @discardableResult
    private func gesture(_ names: [String], times: Int = 1, waking: Bool = false, event: String? = nil) -> Bool {
        guard window.isVisible, waking || (!asleep && !transitioning), !reduceMotion, packLoader != nil, let load = extraLoader else { return false }
        var names = names
        if let event, let k = eventChoice?(event) { names.insert(Self.gestureName(k), at: 0) }   // the user's pick first, the usual ones as the fallback
        var key = "walk"
        var found: Sprite?
        for n in names where found == nil {   // the first animation in the list the pack really has
            if n.hasPrefix("@") { if let st = PackState(rawValue: String(n.dropFirst())), let c = packLoader?(st), c.frames.count > 1 { found = c; key = st.rawValue } }
            else if n == "Hop" { if let c = packLoader?(.cheer), c.frames.count > 1 { found = c; key = "cheer" } }   // the studio's Hop variation is the pack's cheer art
            else if extraNames.contains(n), let s = load(n), s.frames.count > 1 { found = s; key = "x:" + n }
        }
        guard let sp = found, sp.frames.count > 1 else { return false }
        guard sp.delays.reduce(0, +) > 0.1 else { return false }
        gestureToken += 1
        let tok = gestureToken
        let once = sp.delays.reduce(0, +) / max(animationRate, 0.01)
        gestureSeconds = once * Double(times)
        let wait = 0.0   // no waiting for a matching picture: the animation starts at once, straight after the walk's current frame
        DispatchQueue.main.asyncAfter(owner: "Walker:2719", deadline: .now() + wait) { [weak self] in
            guard let self, tok == self.gestureToken, self.window.isVisible, waking || (!self.asleep && !self.transitioning) else { return }
            self.keepWalkSwap = true; self.swapArt(sp, key: key); self.keepWalkSwap = false
            // Exactly `times` runs, then it holds the last picture until the walk takes over: a late timer can never show the first picture again.
            if let a = self.spriteLayer.animation(forKey: "frames") as? CAKeyframeAnimation, let c = a.copy() as? CAKeyframeAnimation {
                c.repeatCount = Float(times); c.fillMode = .forwards; c.isRemovedOnCompletion = false
                self.spriteLayer.add(c, forKey: "frames")
            }
            self.layout()
            self.moveLiveBubbles()
            DispatchQueue.main.asyncAfter(owner: "Walker:2729", deadline: .now() + once * Double(times)) { [weak self] in
                guard let self, tok == self.gestureToken, waking || !self.asleep else { return }
                self.restoreArt()
            }
        }
        return true
    }

    /// Back to the art the current mood calls for (after a gesture).
    private func restoreArt() {
        keepWalkSwap = true; defer { keepWalkSwap = false }
        if packArtShown { let w = packState; packState = w == .walk ? .idle : .walk; syncPack() }
        else if let b = baseSprite { swapArt(b) }
        if window.isVisible, !transitioning, !asleep { layout() }
        moveLiveBubbles()
    }

    /// A recall / release / wake-up that never reports back (its completion was lost) must not leave the buddy stranded: after `s` seconds
    /// the transition is cleared and the walk rebuilt. One one-shot timer per transition.
    private func watchTransition(_ g: Int, after s: Double) {
        DispatchQueue.main.asyncAfter(owner: "Walker:2749", deadline: .now() + s) { [weak self] in
            guard let self, g == self.generation, self.transitioning else { return }
            txBegin(); CATransaction.setDisableActions(true)   // the repair and the layout reach the screen together
            self.transitioning = false
            self.resetSpriteLayer()
            self.currentWidth = -1; self.lastFrame = .null
            self.layout()
            txCommit()
        }
    }

    private var lastHopAt: CFTimeInterval = 0
    private func hop(_ height: CGFloat, duration: Double) {
        // Several things fire together around a click on the ball (the "!", the app activation's curious "?"): one hop, not two. The bubbles still show.
        let now = CACurrentMediaTime()
        guard now - lastHopAt > 1.5 else { return }
        lastHopAt = now
        if gesture(["Hop"], event: "notice") { return }
        let hop = CAKeyframeAnimation(keyPath: "position.y")
        hop.values = [0, height, 0]
        hop.keyTimes = [0, 0.4, 1]
        hop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        hop.isAdditive = true
        hop.duration = duration
        spriteLayer.add(hop, forKey: "hop")
    }

    /// The pixel-art "!" bubble above the sprite's head (tail pointing down at it). `delay` waits for a pose change to finish.
    private func puffBadge(_ art: BubbleArt? = Bubble.exclaimArt, delay: Double = 0, facing: CGFloat? = nil, duration d: Double = 1) {
        let d = max(d, 1)   // a quick bubble stays up at least a second
        badge?.removeFromSuperlayer()
        guard let art else { return }
        if transitioning { pendingBadge = (art, facing, d); return }   // never over a ball that is rolling somewhere else: it shows once the buddy has appeared
        // Only one bubble at a time: with another one showing (Claude, a build, Focus, music, a pause) its icon is swapped for this one's and put back after.
        if let host = persistentBubble() { swapIcon(of: host, to: art, delay: delay, duration: d); return }
        let bub = makeBubble(art)
        let b = bub.holder, inner = bub.inner
        badgeScale = bubbleScale
        b.position = bubbleSpot()
        bub.glyph.transform = CATransform3DMakeScale(facing ?? facingSign(), 1, 1)   // the frame and position mirror with the sprite; the glyph does not
        b.opacity = 0
        spriteLayer.addSublayer(b)
        badge = b

        let begin = b.convertTime(CACurrentMediaTime(), from: nil) + delay
        let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.3, 1.25, 1]; pop.keyTimes = [0, 0.5, 1]; pop.duration = 0.2
        let life = CAKeyframeAnimation(keyPath: "opacity"); life.values = [0, 1, 1, 0]; life.keyTimes = [0, 0.1 / d, 1 - 0.25 / d, 1].map { NSNumber(value: $0) }; life.duration = d
        for a in [pop, life] { a.beginTime = begin; a.fillMode = .backwards }
        // The longer-lived bubble (Claude, Focus, music, a wander pause) steps aside while this one shows, then returns.
        let away = CAKeyframeAnimation(keyPath: "transform.scale")
        away.values = [1, 0, 0, 1]; away.keyTimes = [0, 0.1 / d, 1 - 0.15 / d, 1].map { NSNumber(value: $0) }; away.duration = d; away.beginTime = begin; away.fillMode = .backwards
        txBegin()
        CATransaction.setCompletionBlock { b.removeFromSuperlayer() }
        for l in ([claudeBubble, buildBubble, focusBubble, awakeBubble, musicBubble, musicNotes] + pauseBubbles.map { Optional($0) }).compactMap({ $0 }) { l.add(away, forKey: "away") }
        inner.add(pop, forKey: "pop")
        b.add(life, forKey: "life")
        txCommit()
    }

    private func persistentBubble() -> CALayer? {
        ([claudeBubble, buildBubble, focusBubble, musicBubble] + pauseBubbles.map { Optional($0) }).compactMap { $0 }.first { $0.superlayer != nil }
    }

    private var iconSwaps: [ObjectIdentifier: (token: Int, glyph: Any?, frame: Any?, anims: [(String, CAAnimation)])] = [:]
    /// The icon of the bubble that is already up changes to `art` for `d` seconds (a little pop), then goes back: no second bubble.
    private var quickIcon: (art: BubbleArt, until: CFTimeInterval, token: Int)?   // the quick icon showing over a long-lived bubble; survives the walk rebuilds an animation switch causes
#if SELFTEST
    private var quickToken = 0 { didSet { WWLog.flag("quickToken", oldValue, quickToken) } }
#else
    private var quickToken = 0
#endif
    /// After a walk rebuild the long-lived bubble is new and shows its own icon again: put the quick one back on it for what is left of its time.
    private func reapplyQuickIcon() {
        guard let q = quickIcon else { return }
        guard CACurrentMediaTime() < q.until else { quickIcon = nil; return }
        guard let h = persistentBubble(), h.name != "quick", let inner = h.sublayers?.first, let frame = inner.sublayers?.first, let glyph = inner.sublayers?.last, frame !== glyph else { return }
        noActions {
            for k in glyph.animationKeys() ?? [] { if (glyph.animation(forKey: k) as? CAPropertyAnimation)?.keyPath == "contents" { glyph.removeAnimation(forKey: k) } }
            frame.contents = q.art.frame; glyph.contents = q.art.glyph
            h.name = "quick"
            musicNotes?.isHidden = true   // the drifting notes belong to the music bubble: while another bubble shows, they stay away
        }
    }

    private func swapIcon(of holder: CALayer, to art: BubbleArt, delay: Double, duration d: Double) {
        quickToken += 1
        let qt = quickToken
        quickIcon = (art, CACurrentMediaTime() + delay + d, qt)
        DispatchQueue.main.asyncAfter(owner: "Walker:2837", deadline: .now() + delay + d + 0.05) { [weak self] in   // the bubble was rebuilt meanwhile: rebuild once more so its own icon returns
            guard let self, self.quickIcon?.token == qt else { return }
            self.quickIcon = nil
            self.musicNotes?.isHidden = false
            if self.persistentBubble()?.name == "quick" { self.restartWalk(); self.layout() }
        }
        let apply: () -> Void = { [weak self, weak holder] in
            guard let self, let holder, holder.superlayer != nil, let inner = holder.sublayers?.first, let frame = inner.sublayers?.first, let glyph = inner.sublayers?.last else { return }
            let id = ObjectIdentifier(holder)
            var saved = self.iconSwaps[id]
            if saved == nil {   // first swap: keep what is showing (the picture and the animations that change it) to put back
                let anims = (glyph.animationKeys() ?? []).compactMap { k -> (String, CAAnimation)? in
                    guard let a = glyph.animation(forKey: k), (a as? CAPropertyAnimation)?.keyPath == "contents", let c = a.copy() as? CAAnimation else { return nil }
                    return (k, c)
                }
                saved = (0, glyph.contents, frame.contents, anims)
            }
            let token = (saved?.token ?? 0) + 1
            saved?.token = token
            self.iconSwaps[id] = saved
            txBegin(); CATransaction.setDisableActions(true)
            for (k, _) in saved?.anims ?? [] { glyph.removeAnimation(forKey: k) }
            frame.contents = art.frame; glyph.contents = art.glyph
            holder.name = "quick"
            self.musicNotes?.isHidden = true
            txCommit()
            let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.7, 1.2, 1]; pop.keyTimes = [0, 0.5, 1]; pop.duration = 0.2
            inner.add(pop, forKey: "swapPop")
            DispatchQueue.main.asyncAfter(owner: "Walker:2865", deadline: .now() + d) { [weak self, weak holder] in
                guard let self, let s = self.iconSwaps[id], s.token == token else { return }   // a later swap carries on
                self.iconSwaps[id] = nil
                guard let holder, holder.superlayer != nil, let inner = holder.sublayers?.first, let frame = inner.sublayers?.first, let glyph = inner.sublayers?.last else { return }
                txBegin(); CATransaction.setDisableActions(true)
                frame.contents = s.frame; glyph.contents = s.glyph
                holder.name = nil
                txCommit()
                for (k, a) in s.anims { glyph.add(a, forKey: k) }
            }
        }
        if delay > 0 { DispatchQueue.main.asyncAfter(owner: "Walker:2876", deadline: .now() + delay, execute: apply) } else { apply() }   // no delay: instant, not on the next turn
    }

    // MARK: Night nap

    /// Called by the app delegate whenever it checks the clock (launch, wake, app switch, midnight).
    /// `force`: the user asked for a nap (Nap now); that outranks Claude and Focus until the next Claude event or Wake Up.
    func setNight(_ n: Bool, force: Bool = false) {
        night = n
        if n { if !asleep && !stirring && !tucking && (force || (claude == .none && !focusOn)) { goToSleep(force: force) } }
        else if asleep { wakeUp(stroll: false) }
        else if tucking { tucking = false; restartWalk(); layout() }   // morning (or Claude) came before it reached the notch
    }

    /// Moves a sleeper's centre out from behind the notch (to the nearer side) if its `width` would overlap it.
    private func avoidNotch(center c: CGFloat, width w: CGFloat, _ screen: NSScreen) -> CGFloat {
        guard let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea else { return c }
        let left = l.maxX - screen.frame.minX, right = r.minX - screen.frame.minX   // the notch spans left...right
        guard c + w / 2 > left - 8, c - w / 2 < right + 8 else { return c }
        return c < (left + right) / 2 ? left - 8 - w / 2 : right + 8 + w / 2
    }

    /// Upright sprite facing `dir` (±1), then turned by `angle` about its centre.
    private func pose(_ angle: CGFloat, dir: CGFloat) -> CATransform3D {
        CATransform3DConcat(CATransform3DMakeScale(dir, 1, 1), CATransform3DMakeRotation(angle, 0, 0, 1))
    }

    /// How far the sprite sinks while asleep (points); it rises again when it wakes.
    var napDip: CGFloat = 2
    var gameHolding = false         // the menu bar runner is open: the buddy plays in it instead of walking
#if SELFTEST
    var suppressed = false { didSet { WWLog.flag("suppressed", oldValue, suppressed) } }          // meeting mode: stay hidden whatever else is going on
#else
    var suppressed = false          // meeting mode: stay hidden whatever else is going on
#endif
#if SELFTEST
    private(set) var focusOn = false { didSet { WWLog.flag("focusOn", oldValue, focusOn) } }   // Focus timer running: brisk steady walk and an hourglass; outranks music and below Claude
#else
    private(set) var focusOn = false   // Focus timer running: brisk steady walk and an hourglass; outranks music and below Claude
#endif
    private var focusBubble: CALayer?
    var ambientSpeed: CGFloat = 1    // Mac awareness: slower while hot, short on memory or in Low Power Mode (multiplies with speedFactor)
    private(set) var ambientLook: AmbientLook = .none
    private var ambientGlow = false
    var speedFactor: CGFloat = 1     // battery reactions: slower when low, faster while charging (on top of the user's speed)
#if SELFTEST
    var musicOn = false { didSet { WWLog.flag("musicOn", oldValue, musicOn) } }             // Spotify / Music is playing
#else
    var musicOn = false             // Spotify / Music is playing
#endif
#if SELFTEST
    private(set) var buildTool: BuildTool? { didSet { WWLog.flag("buildTool", oldValue, buildTool) } }   // a build is running: hammer bubble with the tool's badge (below Claude, above Focus and music)
#else
    private(set) var buildTool: BuildTool?   // a build is running: hammer bubble with the tool's badge (below Claude, above Focus and music)
#endif
    private var buildBubble: CALayer?
    private var musicNotes: CALayer?    // drifting ♪ ♫ ♪ beside the bubble, only in album-cover mode (the bubble then carries the cover, not the notes)
    private var musicTrack: Track?
    private var musicCover: BubbleArt?   // the album cover to show in the music bubble instead of the notes (nil = notes)

    /// What Claude Code is doing. It has the top priority: while it is not `.none` nothing below it (music, menu "!", emotes,
    /// wander pauses, sleeping) shows. Order of importance: Claude > music > menu click > wander / sleeping.
    enum ClaudeMood { case none, working, waiting, done }
#if SELFTEST
    private(set) var claude: ClaudeMood = .none { didSet { WWLog.flag("claude", oldValue, claude) } }
#else
    private(set) var claude: ClaudeMood = .none
#endif
    private(set) var claudeTool: ClaudeTool?   // what Claude is using while it works (a hook's tool name); nil = the plain spark
    var onClaudeDone: (() -> Void)?     // the "done" cheer has finished
    private var claudeBubble: CALayer?
    private var lastWalkSW: CGFloat = 0           // the picture width the last walk was laid out with (see startWalk)
    private var holdPoint: (x: CGFloat, right: Bool)?   // where the sprite stands while it waits (no walk running)
    var onMoodChange: (() -> Void)?   // the pack mood (and so the buddy's face in the panel) changed
    var onNapChange: ((Bool) -> Void)?   // fell asleep / woke up (the menu bar icon follows)
    private var musicBubble: CALayer?
    private var axisLayer: CALayer?   // carries the bubbles: follows the sprite's x and flips with it
    /// The chat bubble is not part of any animation: there is ONE set of live bubbles, and each animation only brings its own nudge, size and mirror
    /// (`bubbleProvider`, what the studio saved for that variation). The walk uses the bar's own values; an animation with none saved does too.
    var bubbleProvider: ((String) -> (dx: CGFloat, dy: CGFloat, scale: CGFloat, flip: Bool)?)?
    private var artBubble: (dx: CGFloat, dy: CGFloat, scale: CGFloat, flip: Bool)?
    private var barBubbleDX: CGFloat = 0, barBubbleDY: CGFloat = 0, barBubbleScale: CGFloat = 1, barBubbleFlip = false
    private var badgeScale: CGFloat = 1
    static let claudeDoneSeconds: Double = 5
#if SELFTEST
    private var claudeDoneToken = 0 { didSet { WWLog.flag("claudeDoneToken", oldValue, claudeDoneToken) } }
#else
    private var claudeDoneToken = 0
#endif
    private var claudeDoneAt: CFTimeInterval?   // when the current "done" bubble began (it keeps its place in its 8 s across walk rebuilds)
    var bubbleFlip: Bool { get { artBubble?.flip ?? barBubbleFlip } set { barBubbleFlip = newValue } }   // the bubbles are mirrored: tail on the other side, nudge on the other side (the glyph still faces forward)
    var baseEffDX: CGFloat { bubbleFlip ? -bubbleDX : bubbleDX }
    var effDX: CGFloat { baseEffDX }   // the bubble never moves to clear another animation's picture
    var bubbleDX: CGFloat { get { artBubble?.dx ?? barBubbleDX } set { barBubbleDX = newValue } }   // speech bubble nudge from the default spot (points; user setting)
    var bubbleDY: CGFloat { get { artBubble?.dy ?? barBubbleDY } set { barBubbleDY = newValue } }
    var bubbleScale: CGFloat { get { artBubble?.scale ?? barBubbleScale } set { barBubbleScale = newValue } }   // speech bubble size (user setting; 1 = one point per bubble pixel)
    /// The animation changed: the bubble that is showing keeps its drawing and only moves / resizes to the new animation's nudge.
    /// Puts the walk-following bubbles at their spot (the walk's, whichever art shows; a custom variation's own nudge).
    private func restandBubbles() {
        let p = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        for b in pauseBubbles { b.position = p }
        musicBubble?.position = p; claudeBubble?.position = p; buildBubble?.position = p
        musicNotes?.position = CGPoint(x: effDX + (bubbleFlip ? -14 : 14), y: bubbleBaseY + bubbleDY + 4)
    }

    private func moveLiveBubbles() {
        #if SELFTEST
        WWLog.write("bubbleMove", "badge=\(badge?.superlayer != nil)")
        #endif
        guard let b = badge, b.superlayer != nil else { return }
        noActions {
            b.position = bubbleSpot()
            restyle(b)
            badgeScale = bubbleScale
        }
    }

    /// Redraws a bubble in place at the current size and mirror (the layers keep their pictures; nothing animates, so it is instant).
    private func restyle(_ holder: CALayer) {
        guard let inner = holder.sublayers?.first, let frame = inner.sublayers?.first, let glyph = inner.sublayers?.last, frame !== glyph else { return }
        let sc = bubbleScale
        inner.bounds = CGRect(x: 0, y: 0, width: 16 * sc, height: 16 * sc)
        inner.anchorPoint = CGPoint(x: bubbleFlip ? 0.6 : 0.4, y: 0)
        frame.bounds = inner.bounds
        if bubbleFlip { frame.anchorPoint = CGPoint(x: 0.5, y: 0.5); frame.position = CGPoint(x: 8 * sc, y: 8 * sc); frame.transform = CATransform3DMakeScale(-1, 1, 1) }
        else { frame.anchorPoint = .zero; frame.position = .zero; frame.transform = CATransform3DIdentity }
        glyph.bounds = inner.bounds
        glyph.position = CGPoint(x: 8 * sc, y: 8 * sc)
        glyph.transform = CATransform3DMakeScale(facingSign(), 1, 1)   // the glyph faces forward whichever way the sprite faces
        holder.transform = CATransform3DIdentity
    }
    private var sample: CALayer?
    private var sampleToken = 0

    /// Lying down turns the sprite 90° onto its back: left if it was heading right, right if heading left (never upside down).
    private var lyingAngle: CGFloat { sleepRight ? .pi / 2 : -.pi / 2 }
    private var napFacing: CGFloat { (flipped ? -1 : 1) * (sleepRight ? 1 : -1) }

    /// Stepped keyframes between two angles (matrix interpolation through a mirrored transform is unreliable, so no single jump).
    private func turn(from a: CGFloat, to b: CGFloat) -> CAKeyframeAnimation {
        let k = CAKeyframeAnimation(keyPath: "transform")
        k.values = (0...3).map { NSValue(caTransform3D: pose(a + (b - a) * CGFloat($0) / 3, dir: napFacing)) }
        k.duration = 0.3
        k.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return k
    }

    /// Stops where it is and dozes off (or does so when next shown, if hidden).
    /// Sleep is refused until this moment (a buddy that has just been thrown out stays awake a little).
    private var sleepHoldUntil: CFTimeInterval = 0
    var onSleepHoldEnd: (() -> Void)?   // the hold is over: the app re-checks bedtime
    private var holdToken = 0
    private func holdSleep(seconds: Double) {
        sleepHoldUntil = CACurrentMediaTime() + seconds
        holdToken += 1; let t = holdToken
        DispatchQueue.main.asyncAfter(owner: "Walker:3031", deadline: .now() + seconds + 0.05) { [weak self] in
            guard let self, t == self.holdToken else { return }
            self.onSleepHoldEnd?()
        }
    }

    /// A sleeper that is about to be thrown out of its ball wakes up silently (no hop): it comes out awake.
    private func wakeForSpawn() {
        guard asleep else { return }
        inBed = false; asleep = false
        onNapChange?(false)
        zzz?.removeFromSuperlayer(); zzz = nil
        spriteLayer.removeAnimation(forKey: "breathe")
        syncPack()   // back to the walking art (transitioning is already set, so no walk starts)
        spriteLayer.transform = CATransform3DMakeScale(flipped ? -1 : 1, 1, 1)
        lastFrame = .null
    }

    private func goToSleep(force: Bool = false) {
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        guard !asleep, !transitioning, force || (claude == .none && !focusOn) else { return }
        guard force || CACurrentMediaTime() >= sleepHoldUntil else { return }   // just spawned: awake for a moment first   // Claude and Focus outrank sleeping
        if tryBed() { return }
        napTransition = true; defer { napTransition = false }
        clearAmbientLayer()
        syncPack(sleeping: true)   // a pack with sleeping art swaps to it before anything is measured
        let screen = NSScreen.screens.first
        let sw = sprite.size.width
        let sh = sprite.size.height
        let screenW = screen?.frame.width ?? 1440
        let dist = max(screenW - sw, 0)
        let cur = currentPosition()
        sleepRight = cur?.right ?? true
        let lie = max(sw, sh)   // lying down, the sprite is as wide as it is tall
        var c = (cur?.x ?? dist * 0.6) + sw / 2
        c = min(max(c, lie / 2), max(screenW - lie / 2, lie / 2))
        if let screen { c = avoidNotch(center: c, width: lie, screen) }
        sleepX = min(max(c - sw / 2, 0), dist)
        flushStats()
        walk = nil
        walkID += 1
        stirring = false
        asleep = true
        clearPauseBubbles()
        clearMusic()
        clearAxis()
        removeWalkAnimations()
        // Whatever picture animation the walk had (the walk / idle / extras mix included) goes, with any pending hop: asleep, the only content
        // animation is the Sleep art itself (or the single frozen picture), never the idle mix with its random extras.
        spriteLayer.removeAnimation(forKey: "frames"); spriteLayer.removeAnimation(forKey: "hop"); idleMix = false
        if !sleepsUpright {   // lying on its side it is frozen on the first frame; the pack's sleeping art keeps breathing
            spriteLayer.contents = sprite.frames[0]
        } else if let a = frameAnimation(for: sprite, startFrame: 0) {   // the pack's own sleeping pictures, nothing mixed in
            spriteLayer.add(a, forKey: "frames")
            framesStamp = CACurrentMediaTime(); framesOffset = a.timeOffset
        }
        lastFrame = .null
        onNapChange?(true)
        if window.isVisible { layout() }
    }

    /// Sleeping in the notch: the sprite walks to the nearer edge of the notch, hops in (the hardware has no pixels there, so it is
    /// out of sight) and sleeps there; only the z's drift out of the edge. It uses the portals' own span, so the Portal position /
    /// width settings and the Default portal switch apply. Returns whether it took over (not on a Mac without a usable notch).
    private func tryBed() -> Bool {
        guard notchBed, let n = notchSpan(), let screen = NSScreen.screens.first else { return false }
        let sw = sprite.size.width
        let dist = max(screen.frame.width - sw, 0)
        guard n.l - sw >= 0, n.r <= dist else { return false }
        let cur = currentPosition()
        let from = cur?.x ?? min(max(dist * 0.6, 0), dist)
        let left = from + sw / 2 < (n.l + n.r) / 2
        let edge = left ? n.l - sw : n.r
        // Hidden, no walk running or Reduce Motion: just be in bed, with no walk to it.
        guard window.isVisible, !reduceMotion, let cur, currentWidth > 0 else { enterBed(edge: edge, left: left); return true }
        let slide = sw * 0.5
        var legs: [Leg] = []
        let d = abs(edge - cur.x)
        if d > 0.5 { legs.append(Leg(dur: min(Double(d) / Double(max(speed * speedFactor * ambientSpeed, 1) * 1.6), 14), from: cur.x, to: edge)) }   // hurries home a little
        legs.append(Leg(dur: 0.22, from: edge, to: left ? edge + slide : edge - slide, kind: .portalIn))
        bedLeft = left; bedEdge = edge
        buildWalk(width: currentWidth, resume: cur, once: true, tuck: legs)
        return true
    }

    /// Asleep in the notch (the tuck-in walk is over, or there was none).
    private func enterBed(edge: CGFloat, left: Bool) {
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        clearAmbientLayer()
        flushStats()
        walk = nil
        walkID += 1
        stirring = false
        tucking = false
        sleepX = edge
        sleepRight = !left                 // it will come out heading away from the notch
        bedLeft = left; bedEdge = edge
        inBed = true
        asleep = true
        clearPauseBubbles()
        clearMusic()
        clearAxis()
        removeWalkAnimations()
        spriteLayer.removeAnimation(forKey: "frames")
        spriteLayer.contents = sprite.frames[0]
        lastFrame = .null
        onNapChange?(true)
        if window.isVisible { layout() }
    }

    /// Puts the bed in the notch: the sprite is invisible there, the shadow gone, and the z's float out of the edge it went in at.
    /// False when the notch is gone (setting off, no notch), in which case the sleeper lies down where it went in.
    private func settleBed(_ frame: NSRect, _ screen: NSScreen) -> Bool {
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        guard notchBed, let n = notchSpan() else { return false }
        let sw = sprite.size.width, sh = sprite.size.height
        guard n.l - sw >= 0, n.r <= max(screen.frame.width - sw, 0) else { return false }
        sleepX = bedLeft ? n.l - sw : n.r   // follows the portals when their position or width changes
        let local = screen.frame.minX - frame.minX
        txBegin()
        CATransaction.setDisableActions(true)
        spriteLayer.position = CGPoint(x: local + (n.l + n.r) / 2, y: sh / 2)
        spriteLayer.transform = pose(0, dir: napFacing)
        spriteLayer.opacity = 0
        shadowLayer?.removeAllAnimations()
        shadowLayer?.opacity = 0
        txCommit()
        spriteLayer.removeAnimation(forKey: "breathe")
        let top = screen.frame.maxY - frame.minY
        addZzz(base: CGPoint(x: local + (bedLeft ? n.l - 8 : n.r + 8), y: min(sh * 0.5 + 8, top - 18)), side: bedLeft ? -1 : 1, screen: screen)
        return true
    }

    /// Three z's drifting up and fading, staggered (render-server animations), starting at `base` and leaning towards `side`.
    private func addZzz(base: CGPoint, side: CGFloat, screen: NSScreen) {
        zzz?.removeFromSuperlayer()
        guard let host = stageLayer else { return }
        let box = CALayer()
        for (i, size) in [8, 10, 12].enumerated() {
            let z = CATextLayer()
            z.string = "z"
            z.font = NSFont.boldSystemFont(ofSize: CGFloat(size))
            z.fontSize = CGFloat(size)
            z.foregroundColor = CGColor(gray: 1, alpha: 1)
            z.shadowColor = CGColor(gray: 0, alpha: 1)
            z.shadowOpacity = 0.6
            z.shadowRadius = 1
            z.shadowOffset = .zero
            z.contentsScale = screen.backingScaleFactor
            z.alignmentMode = .center
            z.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
            z.position = base
            z.opacity = 0
            box.addSublayer(z)
            let drift = CABasicAnimation(keyPath: "position"); drift.isAdditive = true
            drift.fromValue = NSValue(point: .zero); drift.toValue = NSValue(point: NSPoint(x: side * 10, y: 14))
            let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.2, 0.65, 1]
            let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.6; grow.toValue = 1.15
            let group = CAAnimationGroup()
            group.animations = [drift, fade, grow]
            group.duration = 2.4
            group.repeatCount = .infinity
            group.beginTime = CACurrentMediaTime() + Double(i) * 0.8
            z.add(group, forKey: "zzz")
        }
        host.addSublayer(box)
        zzz = box
    }

    /// Lays the sleeper down on its side and starts the (render-server) breathing and "z z z" animations.
    private func settleNap(_ frame: NSRect, _ screen: NSScreen) {
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        if inBed { if settleBed(frame, screen) { return }; inBed = false }   // the notch is gone: lie down where it went in
        let sw = sprite.size.width, sh = sprite.size.height
        let upright = sleepsUpright
        let local = screen.frame.minX + sleepX - frame.minX
        let first = spriteLayer.animation(forKey: "breathe") == nil
        txBegin()
        CATransaction.setDisableActions(true)
        spriteLayer.position = CGPoint(x: local + sw / 2, y: upright ? sh / 2 : sw / 2 - napDip)   // on its side it is as tall as it was wide, and a little lower
        spriteLayer.transform = pose(upright ? 0 : lyingAngle, dir: napFacing)
        spriteLayer.opacity = upright ? 1 : 0.8   // a pack's own sleeping art is shown as drawn: no turning, no sinking, no dimming
        txCommit()

        if first {
            if !reduceMotion && !upright {   // ease down from standing
                spriteLayer.add(turn(from: 0, to: lyingAngle), forKey: "lie")
                let drop = CABasicAnimation(keyPath: "position.y"); drop.isAdditive = true
                drop.fromValue = sh / 2 - (sw / 2 - napDip); drop.toValue = 0; drop.duration = 0.3
                spriteLayer.add(drop, forKey: "lieDrop")
            }
            let rise = CAKeyframeAnimation(keyPath: "position.y")   // chest rising and falling
            rise.values = [0, 1.5, 0]; rise.isAdditive = true
            rise.duration = 2.6
            rise.repeatCount = .infinity
            rise.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            spriteLayer.add(rise, forKey: "breathe")
        }

        placeShadow(sw: max(sw, sh), follow: nil, staticX: local + sw / 2)   // a shadow under the sleeper
        let top = screen.frame.maxY - frame.minY
        let side: CGFloat = upright ? napFacing : (sleepRight ? -1 : 1)   // the head is at the left when it rotated left, at the right otherwise
        let zy = upright ? sh * 0.8 : sw + 8
        addZzz(base: CGPoint(x: local + sw / 2 + side * (upright ? sw * 0.4 : sh * 0.35), y: min(zy, top - 18)), side: side, screen: screen)
    }

    /// Re-lays a sleeping sprite after the sleep depth changed.
    func restartNap() { if asleep { lastFrame = .null; layout() } }

    /// "Wake Up" in the menu has the sprite jump up with a "!" and stroll around a while before dozing off again
    /// (if it is still night).
    func wake() { wakeUp(stroll: true) }

    /// Wake-up: a jump, then either a short stroll (if it is still night, so it dozes off again afterwards) or the usual walk.
    private func wakeUp(stroll: Bool) {
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        guard asleep, !transitioning else { return }
        let fromBed = inBed
        let upright = sleepsUpright
        inBed = false
        asleep = false
        onNapChange?(false)
        zzz?.removeFromSuperlayer(); zzz = nil
        spriteLayer.removeAnimation(forKey: "breathe")
        transitioning = true   // layout may run meanwhile but must leave the walk to us (set before syncPack, which lays out: it once started a walk at the far left)
        syncPack()   // back to the walking art
        generation += 1
        let g = generation
        watchTransition(g, after: 6)
        lastFrame = .null
        layout()
        currentWidth = lastFrame.isNull ? -1 : lastFrame.width
        guard window.isVisible else { transitioning = false; currentWidth = -1; startFrameAnimation(); return }   // sleeping removed the GIF's frames: put them back even if nothing is shown yet

        let sw = sprite.size.width, sh = sprite.size.height
        txBegin()
        CATransaction.setDisableActions(true)
        spriteLayer.position = CGPoint(x: sleepX + sw / 2, y: sh / 2)
        spriteLayer.transform = pose(0, dir: napFacing)
        spriteLayer.opacity = 1
        txCommit()
        startFrameAnimation()
        if fromBed {   // pops out of the notch's edge (it was out of sight in there)
            if !reduceMotion {
                let appear = CABasicAnimation(keyPath: "opacity"); appear.fromValue = 0; appear.toValue = 1; appear.duration = 0.22
                spriteLayer.add(appear, forKey: "standUp")
            }
        } else if !reduceMotion && !upright {   // stand back up from lying on its side
            spriteLayer.add(turn(from: lyingAngle, to: 0), forKey: "standUp")
            let rise = CABasicAnimation(keyPath: "position.y"); rise.isAdditive = true
            rise.fromValue = sw / 2 - napDip - sh / 2; rise.toValue = 0; rise.duration = 0.3
            spriteLayer.add(rise, forKey: "standUpRise")
        }
        if reduceMotion {
            transitioning = false
            startWalk(width: currentWidth, resume: (sleepX, sleepRight), once: stroll)
            return
        }
        let own = gesture(["Hop"], waking: true, event: "wake")   // the pack's own Hop, else a made-up jump
        if !own { hop(16, duration: 0.4) }
        if !fromBed { typeFlair(typesProvider?() ?? [], at: CGPoint(x: sleepX + sw / 2, y: sh * 0.15)) }   // the buddy's type shows where it wakes (like where it is thrown out)
        puffBadge(delay: 0.25, facing: napFacing)   // once it is upright again
        DispatchQueue.main.asyncAfter(owner: "Walker:3293", deadline: .now() + (own ? gestureSeconds + 0.1 : 0.45)) { [weak self] in   // one-shot: lets the jump land
            guard let self, g == self.generation, self.transitioning else { return }
            self.transitioning = false
            if self.currentWidth <= 0 { self.currentWidth = self.stageFrame.width }   // the Hop art's swap may have reset it: never walk a zero-width bar
            self.lastFrame = .null; self.layout()   // the Hop's art put the window at its own height; the walk's height must come back (restoreArt skipped it while transitioning)
            self.lastFrame = self.stageFrame
            self.startWalk(width: self.currentWidth, resume: (self.sleepX, self.sleepRight), once: stroll)
        }
    }

    /// The stroll has finished (animations ended): back to sleep if it is still night, else the usual walk.
    private func strollFinished() {
        let tucked = tucking
        stirring = false
        tucking = false
        if tucked, night, claude == .none, !focusOn { enterBed(edge: bedEdge, left: bedLeft); return }   // it reached the notch
        if night { goToSleep() }
        if !asleep, !tucking { startWalk(width: currentWidth, resume: currentPosition() ?? (sleepX, true)) }   // not sleeping after all (Focus, Claude, morning)
    }

    /// True if another app has a window covering the whole screen, menu bar area included (a fullscreen video
    /// or movie can leave the menu bar reported as visible). Only called from `layout()`, i.e. on notifications.
    /// Normal windows sit at layer 0 and shielding-level players far above; overlays such as Notification
    /// Center (layer 23) and the desktop (negative layers) are ignored, as are maximized windows below the bar.
    /// The one hide decision. The window server says what kind of Space is showing (a fullscreen / Split View Space: never); on a normal desktop the bar
    /// and the covering-window rules still apply (auto-hidden bar, shielding-level players). Without the private calls only the geometry rules run.
    /// The window belongs to the normal desktops only (see `SpaceMembership`), never to a fullscreen Space. Safe to call again at any time (a new desktop
    /// was created, a fullscreen Space appeared); without the private calls the window keeps `.canJoinAllSpaces` and the hide / park rules do the work.
    func confineToDesktops() {
        guard window.windowNumber > 0 else { return }
        if SpaceMembership.available, SpaceMembership.primarySpaces() != nil {
            if window.collectionBehavior.contains(.canJoinAllSpaces) { window.collectionBehavior = [.stationary, .ignoresCycle] }
            if !SpaceMembership.confine(windowNumber: window.windowNumber) {
                window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]   // verification failed: never risk a window that is on no Space; the hide / park rules take over
            }
        } else if !window.collectionBehavior.contains(.canJoinAllSpaces) {
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
        if SpaceLog.on { SpaceLog.note("confine: \(SpaceMembership.lastSummary) behavior=\(window.collectionBehavior.rawValue)") }
    }

#if SELFTEST
    private var spaceHidden = false { didSet { WWLog.flag("spaceHidden", oldValue, spaceHidden) } }   // the last shouldShow said no because of the Space, not the bar
#else
    private var spaceHidden = false   // the last shouldShow said no because of the Space, not the bar
#endif
#if SELFTEST
    private var parked = false { didSet { WWLog.flag("parked", oldValue, parked) } }        // window ordered in but transparent (see layoutBody)
#else
    private var parked = false        // window ordered in but transparent (see layoutBody)
#endif

    /// `invisible: false` = the window is confined to the normal desktops (see `confineToDesktops`), so on a fullscreen Space it is simply not there and needs
    /// no hiding at all: it stays fully opaque, and coming back to the desktop shows it the instant the Space appears (no notification to wait for).
    private func park(invisible: Bool) {
        if !parked { flushStats(); statsMark = nil }
        parked = true
        if invisible { window.alphaValue = 0 }
    }

    private func unpark() {
        parked = false
        window.alphaValue = 1
        statsMark = CACurrentMediaTime()
    }

    private func shouldShow(on screen: NSScreen) -> Bool {
        spaceHidden = false
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        var why = "geometry"
        let show: Bool
        if let normal = SpaceGuard.primaryIsNormalDesktop() {
            why = "space"
            show = normal ? (bar > 1 && !fullscreenWindowCovers(screen)) : false
            spaceHidden = !normal
        } else {
            show = bar > 1 && !fullscreenWindowCovers(screen)
        }
        if SpaceLog.on { SpaceLog.write(show: show, why: why, screen: screen, bar: bar, cover: lastCover, visible: window.isVisible) }
        return show
    }

    private var coverCache: (at: CFTimeInterval, value: Bool)?
    private func fullscreenWindowCovers(_ screen: NSScreen) -> Bool {
        let now = CACurrentMediaTime()
        if let c = coverCache, now - c.at < 0.25 { return c.value }   // layout() also runs at every gesture end: one window-list scan per 250 ms is plenty
        let v = scanFullscreenCover(screen)
        coverCache = (now, v)
        return v
    }
    private var lastCover = "none"
    private func scanFullscreenCover(_ screen: NSScreen) -> Bool {
        let me = Int32(getpid())
        // CoreGraphics coordinates (top left origin). On a notched Mac a fullscreen window is shorter than the screen by the safe-area inset (a reserved black strip),
        // so "covers the screen" means "covers everything below the notch strip and reaches up into the menu bar zone": a maximized window starts at the bar's
        // bottom edge and never does, so a maximized window does not hide the buddy.
        let inset = screen.safeAreaInsets.top
        let barH = screen.frame.maxY - screen.visibleFrame.maxY
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        lastCover = "none"
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let layer = w[kCGWindowLayer as String] as? Int, layer == 0 || layer > 1_000_000,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict) else { continue }
            if b.minX <= screen.frame.minX + 1, b.width >= screen.frame.width - 1, b.height >= screen.frame.height - inset - 1, b.minY < max(barH, 1) - 0.5 {
                lastCover = "\(w[kCGWindowOwnerName as String] as? String ?? "?") layer=\(layer) \(b)"
                return true
            }
        }
        return false
    }

    /// Lay the walker along the primary screen's menu bar, or hide it if the bar is hidden.
    /// The fixed window's rectangle: from the lowest stand height to above the tallest size, the whole width.
    private func envelope(_ screen: NSScreen) -> NSRect {
        let base = screen.visibleFrame.maxY - 2
        let bottom = base + CGFloat(variantOffsetRange.lowerBound), top = base + CGFloat(offsetRange.upperBound + sizeRange.upperBound)
        return NSRect(x: screen.frame.minX, y: bottom, width: screen.frame.width, height: top - bottom)
    }


    func layout() {
        #if SELFTEST
        if WWLog.snapshot == nil { WWLog.snapshot = { [weak self] in self?.bubbleSnapshot() ?? "" } }
        WWLog.write("layout", "tx=\(txDepth) transitioning=\(transitioning)"); defer { WWLog.checkBubbles() }
        #endif
        txBegin()   // window frame, stage, picture and walk change together: one commit
        layoutBody()
        txCommit()
        if txDepth == 0 { CATransaction.flush() }   // the window server moves the window now: send the layers right away too. Inside an outer transaction (swap / recall hand-over) a flush would commit its half-finished state: the outermost commit sends everything at once
    }

    private func layoutBody() {
        #if SELFTEST
        WWLog.write("layoutBody", "winH=\(Int(stageFrame.height)) winY=\(Int(stageFrame.minY)) visible=\(window.isVisible)")
        #endif
        if suppressed || gameHolding { if !transitioning { hide() }; return }
        guard let screen = NSScreen.screens.first else { hide(); return }
        if !shouldShow(on: screen) {
            // A fullscreen / Split View Space: park the window (fully transparent, still ordered in, walk timeline running) instead of ordering it out, so coming
            // back to the desktop is one alpha change with nothing to re-show. Every other reason to hide (auto-hide bar, video player) still orders it out.
            if spaceHidden, window.isVisible, !transitioning { park(invisible: window.collectionBehavior.contains(.canJoinAllSpaces)) } else { hide() }
            return
        }
        if parked { unpark() }
        // Feet on the bar's bottom edge (2pt overlap so they touch it).
        let frame = NSRect(x: screen.frame.minX, y: screen.visibleFrame.maxY - 2 + (artOffset ?? spriteOffset), width: screen.frame.width, height: artSize ?? spriteHeight)
        // Self-heal: a visible, awake buddy with no walk under way (and no reason to stand) was stranded at the far left; start the walk again.
        if window.isVisible, !asleep, !transitioning, walk == nil, holdPoint == nil, claude != .waiting, !standsForMood, spriteLayer.animation(forKey: "walk") == nil {
            lastFrame = .null; currentWidth = -1
        }
        guard frame != lastFrame || !window.isVisible else { return }
        lastFrame = frame
        // The window itself never changes size or place (it covers every height an animation can have), so there is no moment where the window
        // server and Core Animation disagree about it. What used to be the window is the `stage` layer: it takes the old rectangle in the same
        // Core Animation commit as the new picture, and clips exactly as the window did.
        let env = envelope(screen)
        if window.frame != env { window.setFrame(env, display: false) }
        stageFrame = frame
        txBegin(); CATransaction.setDisableActions(true)
        stage.frame = CGRect(x: 0, y: frame.minY - env.minY, width: frame.width, height: max(frame.height, env.maxY - frame.minY))   // the bottom edge is the clip that matters (a sleeper sinks below it); the top opens to the window's top so a bubble at the walk's height is never cut
        txCommit()
        if !trailLanes.isEmpty { syncTrails(animated: false) }   // the lanes follow the screen's width
        if asleep {
            settleNap(frame, screen)
        } else if abs(frame.width - currentWidth) > 0.5 {
            currentWidth = frame.width
            if !transitioning { startWalk(width: frame.width, resume: currentPosition() ?? (sleepX, sleepRight), once: stirring || tucking) }   // never from the far left: a buddy with no walk running carries on from where it last stood   // a rebuild mid-stroll keeps strolling (a tuck-in ends in a stroll that dozes off again)
        }
        if !window.isVisible {
            // A throw-out is queued: the buddy must not show walking for a moment before the ball opens (the ghost on spawn).
            if !asleep { noActions { spriteLayer.opacity = (spawnPending && !reduceMotion) ? 0 : 1; spriteLayer.isHidden = spawnPending && !reduceMotion } }   // isHidden: the walk's own opacity animations (portal fade) would override a model opacity of 0 and show the old pose until the ball takes over
            if !spawnPending, !reduceMotion {   // any other re-show (fullscreen exit, space change, wake, meeting end, game end): the surface may still hold the last pose, so show it invisible and opaque once this commit is out
                window.alphaValue = 0
                CATransaction.setCompletionBlock { [weak self] in self?.window.alphaValue = 1 }
            }
            if spawnPending, !reduceMotion { window.alphaValue = 0 }   // shown invisible: whatever the window server still holds of the old pose never reaches the screen; the release makes it opaque once its first frame is committed
            confineToDesktops()   // before it is ordered in: it must never be on a fullscreen Space
            window.orderFrontRegardless(); statsMark = CACurrentMediaTime()
        }
        // The window server moves the window now, but Core Animation sends the new layers only at the end of the run loop turn. If something heavy follows
        // (the panel opening), the old picture sat in the new window for a few frames: a ghost behind the buddy. Send the layers right away.
        reapplyQuickIcon()
        reapplySongPop()
        moveLiveBubbles()   // whatever changed the art or the frame: the showing bubble follows the animation's nudge
        if spawnPending { DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.trySpawn()
            if !self.transitioning, !self.asleep, self.spriteLayer.opacity == 0 || self.spriteLayer.isHidden { self.noActions { self.spriteLayer.opacity = 1; self.spriteLayer.isHidden = false } }   // no throw-out came: show it
            if !self.transitioning { self.window.alphaValue = 1 }
        } }   // a queued throw-out goes as soon as the bar is up
    }
}

#if SELFTEST
extension Walker {
    /// Every live bubble layer (name and position), for the state log; the log writes a line when it changes.
    func bubbleSnapshot() -> String {
        var parts: [String] = []
        func add(_ n: String, _ l: CALayer?) { if let l, l.superlayer != nil { parts.append("\(n):\(l.name ?? "-")@\(Int(l.position.x)),\(Int(l.position.y))") } }
        add("badge", badge); add("music", musicBubble); add("claude", claudeBubble); add("build", buildBubble); add("focus", focusBubble); add("awake", awakeBubble)
        for (i, b) in pauseBubbles.enumerated() { add("pause\(i)", b) }
        return parts.joined(separator: " ")
    }
    /// One line describing the walker for Scripts/selftest.sh.
    var selfTestInfo: String {
        "frames=\(spriteLayer.animation(forKey: "frames") != nil) asleep=\(asleep) stirring=\(stirring) transitioning=\(transitioning) visible=\(window.isVisible) music=\(musicOn) "
        + "musicBubble=\(musicBubble != nil) jiggle=\(spriteLayer.animation(forKey: "jiggle") != nil) "
        + "pauseBubbles=\(pauseBubbles.count) badge=\(badge?.superlayer != nil) speedFactor=\(speedFactor) flipped=\(flipped) wander=\(wander) art=\(artKey) anyBadge=\(badge?.superlayer != nil || persistentBubble()?.name == "quick") notesHidden=\(musicNotes.map { $0.isHidden } ?? false) quick=\(persistentBubble()?.name ?? "-") claudeOp=\(claudeBubble.map { String(format: "%.1f", $0.presentation()?.opacity ?? -1) } ?? "-") badgeAt=\(badge.map { "\(Int($0.position.x)),\(Int($0.position.y)),\(String(format: "%.2f", $0.transform.m11))" } ?? "-") spotAt=\(Int(bubbleSpot().x)),\(Int(bubbleSpot().y)) layerH=\(Int(spriteLayer.bounds.height)) layerW=\(Int(spriteLayer.bounds.width)) winH=\(Int(stageFrame.height)) winY=\(Int(stageFrame.minY)) artSig=\(sprite.frames.first.map { "\($0.width)x\($0.height)-\(($0.dataProvider?.data as Data?)?.hashValue ?? 0)" } ?? "") "
        + "focus=\(focusOn) focusBubble=\(focusBubble != nil) awakeBubble=\(awakeBubble != nil) suppressed=\(suppressed) claude=\(claude) claudeBubble=\(claudeBubble != nil) bubbleDX=\(bubbleDX) bubbleDelta=\(bubbleDelta) bubbleNet=\(bubbleNet) badgeNet=\(badgeNet) "
        + "axisFlip=\(axisLayer?.presentation()?.transform.m11 ?? 0) spriteFlip=\(spriteLayer.presentation()?.transform.m11 ?? 0) "
        + "winH=\(Int(stageFrame.height)) winY=\(Int(stageFrame.minY)) spriteH=\(Int(sprite.size.height)) "
        + "frames=\(sprite.frames.count) walking=\(spriteLayer.animation(forKey: "walk") != nil) dip=\(napDip) "
        + "build=\(buildTool?.rawValue ?? "none") buildBubble=\(buildBubble != nil) trails=\(trailLanes.count) notch=\(notchSpan() != nil) pack=\(packState.rawValue) ambient=\(ambientLook) ambientSpeed=\(ambientSpeed) tier=\(badgeTier) cover=\(musicCover != nil) notesAnim=\(musicBubble.flatMap { glyphOf($0) }?.animation(forKey: "notes") != nil) driftNotes=\(musicNotes != nil)"
        + " zzz=\(zzz != nil) spriteOpacity=\(String(format: "%.2f", spriteLayer.presentation()?.opacity ?? -1)) inNotch=\(notchSpan().map { spriteLayer.position.x >= $0.l && spriteLayer.position.x <= $0.r } ?? false)"
       
        + " feetLit=\(footBox?.sublayers?.filter { ($0.presentation()?.opacity ?? 0) > 0.05 }.count ?? 0)"
        + " upright=\(sleepsUpright) sleepAngle=\(String(format: "%.2f", abs(atan2(spriteLayer.presentation()?.transform.m12 ?? spriteLayer.transform.m12, abs(spriteLayer.presentation()?.transform.m11 ?? spriteLayer.transform.m11)))))"
        + " tool=\(claudeTool?.rawValue ?? "none") inBed=\(inBed) tucking=\(tucking) feet=\(footCount) shadow=\(shadowLayer.map { $0.opacity > 0 && $0.animation(forKey: "follow") != nil ? "walking" : ($0.opacity > 0 ? "still" : "hidden") } ?? "none")"
        + " glow=\(spriteLayer.animation(forKey: "strain") != nil ? (ambientLook == .hot ? "hot" : "strained") : "none") glowOpacity=\(String(format: "%.2f", spriteLayer.presentation()?.shadowOpacity ?? -1)) glowRed=\(Int(((spriteLayer.shadowColor?.components?.first ?? 0) * 100).rounded()))"
    }
}
#endif

#if SELFTEST
extension Walker {
    /// Throws the buddy out of a ball at the right end of the bar and samples the sequence (ball position and opacity, buddy scale and opacity).
    func selfTestSpawn(done: @escaping (String) -> Void) {
        guard let screen = NSScreen.screens.first else { done("nobar"); return }
        release(from: NSPoint(x: screen.frame.maxX - 120, y: stageFrame.minY + 12))
        var log: [String] = []
        let layerOf = { [weak self] () -> CALayer? in self?.spriteLayer.superlayer?.sublayers?.first { $0 !== self?.spriteLayer && $0.contents != nil && $0.bounds.width == 16 } }
        for (i, t) in [0.12, 0.5, 1.0, 1.6, 1.9, 2.3, 2.6].enumerated() {
            DispatchQueue.main.asyncAfter(owner: "Walker:3527", deadline: .now() + t) { [weak self] in
                guard let self else { return }
                let b = layerOf()?.presentation()
                let sp = self.spriteLayer.presentation()
                log.append(String(format: "t%.2f ball=%@ bx=%.0f bo=%.1f sprite sc=%.2f o=%.2f sx=%.0f", t, b == nil ? "no" : "yes", b?.position.x ?? 0, b?.opacity ?? 0, abs(sp?.transform.m11 ?? 0), sp?.opacity ?? 0, sp?.position.x ?? 0))
                if i == 6 { done(log.joined(separator: " | ") + " sleepX=\(Int(self.sleepX)) transitioning=\(self.transitioning)") }
            }
        }
    }

    /// Samples the sprite's real x every 25 ms for `seconds` and reports the readings (to catch it showing up at the wrong spot).
    func selfTestTrace(seconds: Double, done: @escaping (String) -> Void) {
        var xs: [Int] = []
        let n = Int(seconds / 0.025)
        for i in 0..<n {
            DispatchQueue.main.asyncAfter(owner: "Walker:3542", deadline: .now() + Double(i) * 0.025) { [weak self] in
                guard let self else { return }
                let l = self.spriteLayer.presentation() ?? self.spriteLayer
                xs.append(self.window.isVisible ? Int(l.position.x) : -1)
                if i == n - 1 { done("min=\(xs.filter { $0 >= 0 }.min() ?? -1) max=\(xs.max() ?? -1) first=\(xs.prefix(10).map(String.init).joined(separator: ",")) all=\(stride(from: 0, to: xs.count, by: 4).map { String(xs[$0]) }.joined(separator: ","))") }
            }
        }
    }

    /// Samples every layer under the window every 8 ms and prints the samples where the set of visible layers or the sprite's box changes.
    func selfTestLayers(seconds: Double, done: @escaping (String) -> Void) {
        var log: [String] = [], last = ""
        let n = Int(seconds / 0.008)
        for i in 0..<n {
            DispatchQueue.main.asyncAfter(owner: "Walker:3556", deadline: .now() + Double(i) * 0.008) { [weak self] in
                guard let self, let host = self.stageLayer else { return }
                var parts: [String] = []
                func walk(_ l: CALayer, _ d: Int) {
                    let p = l.presentation() ?? l
                    if p.opacity > 0.01, !p.isHidden, p.bounds.width > 0, (l.contents != nil || l === self.spriteLayer || l.backgroundColor != nil) {
                        let img = (p.contents as AnyObject?).map { $0 as! CGImage }
                        let ab = p.convert(CGPoint.zero, to: host.presentation() ?? host)
                    parts.append(String(format: "%@[%.0fx%.0f @%.0f,%.0f o%.1f img%dx%d]", l === self.spriteLayer ? "SPRITE" : "L", p.bounds.width, p.bounds.height, ab.x, ab.y, p.opacity, img?.width ?? 0, img?.height ?? 0))
                    }
                    for c in l.sublayers ?? [] { walk(c, d + 1) }
                }
                walk(host, 0)
                let sig = "win=\(Int(self.stageFrame.height)),\(Int(self.stageFrame.minY)) " + parts.joined(separator: " ")
                if sig != last, true { log.append("t\(Int(Double(i) * 8)) " + sig); last = sig }
                if i == n - 1 { done(log.suffix(400).joined(separator: " || ")) }
            }
        }
    }

    /// Recalls the buddy into a ball at the right end of the bar and samples the sequence.
    func selfTestRecall(done: @escaping (String) -> Void) {
        guard let screen = NSScreen.screens.first else { done("nobar"); return }
        recall(to: NSPoint(x: screen.frame.maxX - 120, y: stageFrame.minY + 12))
        var log: [String] = []
        for (i, t) in [0.02, 0.2, 0.38, 0.41, 0.8, 1.4, 1.9, 2.1].enumerated() {
            DispatchQueue.main.asyncAfter(owner: "Walker:3582", deadline: .now() + t) { [weak self] in
                guard let self else { return }
                let b = self.spriteLayer.superlayer?.sublayers?.first { $0 !== self.spriteLayer && $0.contents != nil && $0.bounds.width == 16 }?.presentation()
                let sp = self.spriteLayer.presentation()
                log.append(String(format: "t%.2f ball=%@ bx=%.0f by=%.0f bo=%.1f sprite sc=%.2f o=%.2f sx=%.0f sy=%.0f fx=%.0f fy=%.0f fw=%.0f", t, b == nil ? "no" : "yes", b?.position.x ?? 0, b?.position.y ?? 0, b?.opacity ?? 0, abs(sp?.transform.m11 ?? 0), sp?.opacity ?? 0, sp?.position.x ?? 0, sp?.position.y ?? 0, sp?.frame.midX ?? 0, sp?.frame.midY ?? 0, sp?.frame.width ?? 0))
                if i == 7 { done(log.joined(separator: " | ") + " visible=\(self.window.isVisible)") }
            }
        }
    }

    /// The steady walk of a 48 pt sprite along a 1470 pt bar, split at a notch, as a list of leg kinds and their end points.
    /// The sun shadow at a given hour: width, sideways lean and darkness (for Scripts/selftest.sh).
    func selfTestSun(_ hours: [Double]) -> String {
        hours.map { h in let s = sunShadow(width: 48, hour: h); return "h\(Int(h)):w=\(Int(s.width)),shift=\(Int(s.shift)),a=\(String(format: "%.2f", s.alpha))" }.joined(separator: " ")
    }

    func selfTestPortal(notchL: CGFloat, notchR: CGFloat) -> String {
        let sw: CGFloat = 48, dist: CGFloat = 1422
        let raw = [Leg(dur: 10, from: 0, to: dist), Leg(dur: 10, from: dist, to: 0), Leg(dur: 2, from: 300, to: 300), Leg(dur: 1, from: 640, to: 640)]
        let legs = portalize(raw, notch: (notchL, notchR), sw: sw, dist: dist)
        let kinds = legs.map { l -> String in switch l.kind { case .move: return l.from == l.to ? "pause" : "move"; case .portalIn: return "in"; case .jump: return "jump"; case .portalOut: return "out" } }
        let inside = legs.contains { $0.kind == .move && $0.from > notchL - sw && $0.from < notchR && $0.to > notchL - sw && $0.to < notchR }
        let total = legs.filter { $0.kind != .jump }.reduce(0.0) { $0 + $1.dur }
        return "kinds=\(kinds.joined(separator: ",")) walkingInsideNotch=\(inside) jumps=\(kinds.filter { $0 == "jump" }.count) pausesMovedOut=\(legs.contains { $0.from == $0.to && $0.from > notchL - sw && $0.from < notchR } ? "no" : "yes") time=\(String(format: "%.1f", total))"
    }

    /// Samples the sprite's real (presentation) x for `seconds` and reports the jumps a portal makes (steps of 100 pt or more).
    func selfTestSampleJumps(seconds: Double) -> String {
        var last: CGFloat?, jumps = 0, maxStep: CGFloat = 0, minUp: CGFloat = 1   // minUp: the sprite's vertical scale; below 1 it is squashed, negative it is upside down
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let up = spriteLayer.presentation()?.transform.m22 { minUp = min(minUp, up) }
            if let x = spriteLayer.presentation()?.position.x {
                if let l = last { let d = abs(x - l); maxStep = max(maxStep, d); if d >= 100 { jumps += 1 } }
                last = x
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        return "minUp=\(String(format: "%.2f", minUp)) jumps=\(jumps) maxStep=\(Int(maxStep)) fade=\(spriteLayer.animation(forKey: "portalFade") != nil) rings=\(portalRings.count)"
    }

    private var liveBubble: CALayer? { claudeBubble ?? musicBubble ?? pauseBubbles.first }
    /// Horizontal distance of the bubble's tail from the sprite's centre, as drawn (positive = to the right on screen).
    var bubbleDelta: String {
        guard let b = liveBubble?.presentation(), let host = stageLayer?.presentation(),
              let spriteX = spriteLayer.presentation()?.position.x else { return "-" }
        return String(format: "%.1f", host.convert(CGPoint.zero, from: b).x - spriteX)
    }
    /// Every layer under the window's content layer (the sprite, bubbles, axis, z's, ...).
    var selfTestLayerCount: Int {
        func count(_ l: CALayer) -> Int { 1 + (l.sublayers ?? []).reduce(0) { $0 + count($1) } }
        return stageLayer.map(count) ?? 0
    }
    /// For the "!" badge / emotes (sprite children): the sprite's mirroring times the glyph's own; +1 = faces forward.
    var badgeNet: String {
        guard let h = badge, let g = glyphOf(h)?.presentation()?.transform.m11, let sp = spriteLayer.presentation()?.transform.m11 else { return "-" }
        return String(format: "%.1f", Double((sp < 0 ? -1 : 1) * (g < 0 ? -1 : 1)))
    }
    /// Product of the axis mirroring and the bubble's own: +1 means the bubble is drawn un-mirrored (readable).
    var bubbleNet: String {
        guard let h = liveBubble, let g = glyphOf(h)?.presentation()?.transform.m11, let a = axisLayer?.presentation()?.transform.m11 else { return "-" }
        return String(format: "%.1f", a * g)
    }
}
#endif
