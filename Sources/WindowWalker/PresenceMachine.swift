import AppKit

// MARK: - Presence: hide, park, spawn, recall, sleep, bed, wake
extension Walker {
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

    func hide() {
        if transitioning {   // cancels a recall / release in flight; the next layout rebuilds the walk
            generation += 1
            transitioning = false
            currentWidth = -1
        }
        flushStats()
        statsMark = nil
        onPresenceChange?()
        restoreWalkArtWhenHidden()   // a gesture cancelled on the way here (its end timer is gone) must not leave its picture for the next appearance
        txBegin(); CATransaction.setDisableActions(true)   // the window goes and the layers are reset in one commit
        if window.isVisible { window.orderOut(nil) }
        window.alphaValue = 1
        parked = false
        resetSpriteLayer()   // after the window is gone: resetting first showed the tiny buddy for a frame
        lastFrame = .null
        txCommit()
    }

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
        pendingCues = []
        watchTransition(g, after: 7)
        if asleep {   // the breathing and the z's stop; the sleeper shrinks into the ball like any other
            for k in ["breathe", "lieDrop"] { spriteLayer.removeAnimation(forKey: k) }; bodyLayer.removeAnimation(forKey: "lie")
            zzz?.removeFromSuperlayer(); zzz = nil
        }

        var from = spriteLayer.presentation()?.position ?? spriteLayer.position
        if let tx = timelineX, !inBed, !asleep || spriteLayer.animation(forKey: "walk") != nil { from.x = tx }
        else if timelineX == nil, !inBed, !asleep, spriteLayer.animationKeys()?.isEmpty ?? true, let lx = lastKnownX { from.x = lx + sprite.size.width / 2 }   // no walk and no animation: the layer sits at 0, the buddy does not   // never form the ball at the bar's left end because a layer was momentarily reset
        let tf = spriteLayer.presentation()?.transform ?? spriteLayer.transform
        let to = local(screenPoint)
        // Every bubble goes at once: nothing floats where the buddy was (after reading where the buddy is: clearing the walk's layers moves it).
        clearPauseBubbles(); clearMusic(); clearClaude(); clearBuild(); clearFocus(); clearAxis()
        removeBadge()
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
            Scheduler.after(t1 + tRoll * 0.9, owner: "Walker.recall") { [weak self] in   // the click
                guard let self, g == self.generation else { return }
                self.spark(at: start)
            }
        }
        txBegin()
        CATransaction.setCompletionBlock { [weak self] in
            ball.removeFromSuperlayer()
            guard let self, g == self.generation else { return }
            self.pop(at: start)
            Scheduler.after(0.3, owner: "Walker.recall") { [weak self] in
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
        pendingCues = []
        clearPauseBubbles(); clearMusic(); clearClaude(); clearBuild(); clearFocus(); clearAxis()   // no bubble hangs where the buddy last stood while the ball rolls elsewhere
        removeBadge()
        sample?.removeFromSuperlayer(); sample = nil
        watchTransition(g, after: 6)
        wakeForSpawn()

        let sw = sprite.size.width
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
        let dest = CGPoint(x: rest, y: 0)   // the feet on the bar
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
        bodyLayer.transform = CATransform3DIdentity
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
                let m = bodyMetrics("x:Rotate")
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
        Scheduler.after(t0, owner: "Walker.release") { [weak self] in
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
            Scheduler.after(0.08, owner: "Walker.release") { [weak self] in self?.window.alphaValue = 1 }
        }
    }

    /// Throws the buddy out now, or queues the throw (the window is not up yet, e.g. the bar is hidden for a moment): it must never be lost.
    func spawn(from p: NSPoint) {
        if window.isVisible, !transitioning, !reduceMotion { spawnPending = false; release(from: p); return }
        if reduceMotion { return }   // no effect: the ordinary layout shows it
        spawnPending = true
        Scheduler.after(4, owner: "Walker.spawn") { [weak self] in self?.spawnPending = false; self?.window.alphaValue = 1 }
        trySpawn()
    }

    func trySpawn() {
        guard spawnPending else { return }
        guard window.isVisible, !asleep, !transitioning, let p = ballProvider?() else { return }
        spawnPending = false
        release(from: p)
    }

    /// Called by the app delegate whenever it checks the clock (launch, wake, app switch, midnight).
    /// `force`: the user asked for a nap (Nap now); that outranks Claude and Focus until the next Claude event or Wake Up.
    func setNight(_ n: Bool, force: Bool = false) {
        night = n
        if n { if !asleep && !stirring && !tucking && (force || (claude == .none && !focusOn)) { goToSleep(force: force) } }
        else if asleep { wakeUp(stroll: false) }
        else if tucking { tucking = false; restartWalk(); layout() }   // morning (or Claude) came before it reached the notch
    }

    func goToSleep(force: Bool = false) {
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
        dropFrameAnimations(); for k in spriteLayer.animationKeys() ?? [] where k.hasPrefix("hop#") { spriteLayer.removeAnimation(forKey: k) }; idleMix = false
        if !sleepsUpright {   // lying on its side it is frozen on the first frame; the pack's sleeping art keeps breathing
            bodyLayer.contents = sprite.frames[0]
        } else if let a = frameAnimation(for: sprite, startFrame: 0) {   // the pack's own sleeping pictures, nothing mixed in
            bodyLayer.add(a, forKey: "frames")
            framesStamp = CACurrentMediaTime(); framesOffset = a.timeOffset
        }
        lastFrame = .null
        onNapChange?(true)
        if window.isVisible { layout() }
    }

    /// Sleeping in the notch: the sprite walks to the nearer edge of the notch, hops in (the hardware has no pixels there, so it is
    /// out of sight) and sleeps there; only the z's drift out of the edge. It uses the portals' own span, so the Portal position /
    /// width settings and the Default portal switch apply. Returns whether it took over (not on a Mac without a usable notch).
    func tryBed() -> Bool {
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
    func enterBed(edge: CGFloat, left: Bool) {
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
        dropFrameAnimations()
        bodyLayer.contents = sprite.frames[0]
        lastFrame = .null
        onNapChange?(true)
        if window.isVisible { layout() }
    }

    /// Puts the bed in the notch: the sprite is invisible there, the shadow gone, and the z's float out of the edge it went in at.
    /// False when the notch is gone (setting off, no notch), in which case the sleeper lies down where it went in.
    func settleBed(_ frame: NSRect, _ screen: NSScreen) -> Bool {
        txBegin(); defer { txCommit() }   // every change of this call reaches the screen in ONE commit (no frame with half of it: a ghost)
        guard notchBed, let n = notchSpan() else { return false }
        let sw = sprite.size.width, sh = sprite.size.height
        guard n.l - sw >= 0, n.r <= max(screen.frame.width - sw, 0) else { return false }
        sleepX = bedLeft ? n.l - sw : n.r   // follows the portals when their position or width changes
        let local = screen.frame.minX - frame.minX
        txBegin()
        CATransaction.setDisableActions(true)
        spriteLayer.position = CGPoint(x: local + (n.l + n.r) / 2, y: 0)
        spriteLayer.transform = actorPose(dir: napFacing)
        bodyLayer.transform = CATransform3DIdentity
        spriteLayer.opacity = 0
        shadowLayer?.removeAllAnimations()
        shadowLayer?.opacity = 0
        txCommit()
        spriteLayer.removeAnimation(forKey: "breathe")
        let top = screen.frame.maxY - frame.minY
        addZzz(base: CGPoint(x: local + (bedLeft ? n.l - 8 : n.r + 8), y: min(sh * 0.5 + 8, top - 18)), side: bedLeft ? -1 : 1, screen: screen)
        return true
    }

    /// Re-lays a sleeping sprite after the sleep depth changed.
    func restartNap() { if asleep { lastFrame = .null; layout() } }

    /// "Wake Up" in the menu has the sprite jump up with a "!" and stroll around a while before dozing off again
    /// (if it is still night).
    func wake() { wakeUp(stroll: true) }

    /// Wake-up: a jump, then either a short stroll (if it is still night, so it dozes off again afterwards) or the usual walk.
    func wakeUp(stroll: Bool) {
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
        spriteLayer.position = CGPoint(x: sleepX + sw / 2, y: 0)
        spriteLayer.transform = actorPose(dir: napFacing)
        bodyLayer.transform = CATransform3DIdentity   // the standUp animation below turns it from lying to upright
        spriteLayer.opacity = 1
        txCommit()
        startFrameAnimation()
        if fromBed {   // pops out of the notch's edge (it was out of sight in there)
            if !reduceMotion {
                let appear = CABasicAnimation(keyPath: "opacity"); appear.fromValue = 0; appear.toValue = 1; appear.duration = 0.22
                spriteLayer.add(appear, forKey: "standUp")
            }
        } else if !reduceMotion && !upright {   // stand back up from lying on its side
            bodyLayer.add(turn(from: lyingAngle, to: 0), forKey: "standUp")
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
        if !fromBed {   // the buddy's type shows where it wakes (like where it is thrown out); its ~40 layers are built one turn later so they never delay the stand-up's first commit
            let at = CGPoint(x: sleepX + sw / 2, y: sh * 0.15)
            Scheduler.after(0, owner: "Walker.wakeUp.flair") { [weak self] in guard let self, g == self.generation else { return }; self.typeFlair(self.typesProvider?() ?? [], at: at) }
        }
        puffBadge(delay: 0.25, facing: napFacing)   // once it is upright again
        Scheduler.after((own ? gestureSeconds + 0.1 : 0.45), owner: "Walker.wakeUp") { [weak self] in   // one-shot: lets the jump land
            guard let self, g == self.generation, self.transitioning else { return }
            self.transitioning = false
            if self.artKey != "walk", self.bodyLease == nil { self.restoreArt() }   // the wake gesture's end was cancelled (hidden / suppressed mid-wake): the Hop art must not carry on into the stroll
            if self.currentWidth <= 0 { self.currentWidth = self.stageFrame.width }   // the Hop art's swap may have reset it: never walk a zero-width bar
            self.lastFrame = .null; self.layout()   // the Hop's art put the window at its own height; the walk's height must come back (restoreArt skipped it while transitioning)
            self.lastFrame = self.stageFrame
            self.startWalk(width: self.currentWidth, resume: (self.sleepX, self.sleepRight), once: stroll)
        }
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

    /// `invisible: false` = the window is confined to the normal desktops (see `confineToDesktops`), so on a fullscreen Space it is simply not there and needs
    /// no hiding at all: it stays fully opaque, and coming back to the desktop shows it the instant the Space appears (no notification to wait for).
    func park(invisible: Bool) {
        if !parked { flushStats(); statsMark = nil }
        parked = true
        if invisible { window.alphaValue = 0 }
    }

    func unpark() {
        parked = false
        window.alphaValue = 1
        statsMark = CACurrentMediaTime()
    }

    func shouldShow(on screen: NSScreen) -> Bool {
        #if SELFTEST
        if ProcessInfo.processInfo.environment["WW_IGNORE_SPACES"] == "1" { spaceHidden = false; return true }   // a probe run while the user is in a fullscreen Space
        #endif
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
}

// MARK: - The presence table
//
//   hidden      window out (bar hidden, meeting, fullscreen Space, no screen)
//   parked      window in but transparent (a Space return is one alpha change)
//   spawning    ball throw-out / swapping / recalling (`transitioning`)
//   walking     on the bar
//   standing    waiting where it is (Claude waiting, a mood stop)
//   strolling   woken and walking back to bed
//   tucking     walking to the notch to sleep
//   asleep      lying down on the bar
//   inBed       asleep inside the notch
//
// The state is READ from the lifecycle flags (they are still stored in Walker; folding them away needs the scenarios
// run on a real screen). Under SELFTEST every change is logged and a move that is not in `legalMoves` is reported.
enum PresenceState: String { case hidden, parked, spawning, walking, standing, strolling, tucking, asleep, inBed }

extension Walker {
    var presence: PresenceState {
        if !window.isVisible { return .hidden }
        if parked { return .parked }
        if transitioning { return .spawning }
        if inBed { return .inBed }
        if asleep { return .asleep }
        if tucking { return .tucking }
        if stirring { return .strolling }
        return holdPoint != nil ? .standing : .walking
    }

    /// Legal moves. Anything else is logged as `illegal` under SELFTEST (never blocked: this stage only observes).
    static let legalMoves: [PresenceState: Set<PresenceState>] = [
        .hidden: [.parked, .spawning, .walking, .asleep, .inBed, .standing],
        .parked: [.hidden, .walking, .standing, .asleep, .inBed, .spawning, .strolling, .tucking],
        .spawning: [.hidden, .walking, .asleep, .standing, .parked],
        .walking: [.hidden, .parked, .spawning, .standing, .tucking, .asleep, .strolling, .inBed],
        .standing: [.hidden, .parked, .spawning, .walking, .asleep, .tucking, .strolling],
        .strolling: [.hidden, .parked, .spawning, .walking, .standing, .tucking, .asleep, .inBed],
        .tucking: [.hidden, .parked, .spawning, .inBed, .asleep, .walking, .standing, .strolling],
        .asleep: [.hidden, .parked, .walking, .strolling, .standing, .spawning],
        .inBed: [.hidden, .parked, .walking, .strolling, .standing, .spawning, .asleep],
    ]
}

#if SELFTEST
extension WWLog {
    private static var lastPresence: PresenceState?
    static var presenceProbe: (() -> PresenceState)?
    /// Called after every logged event: writes a line when the presence changed and flags a move outside the table.
    static func checkPresence() {
        guard let now = presenceProbe?() else { return }
        defer { lastPresence = now }
        guard let was = lastPresence, was != now else { return }
        let legal = Walker.legalMoves[was]?.contains(now) ?? false
        write(legal ? "presence" : "illegal", "\(was.rawValue)->\(now.rawValue)")
    }
}
#endif

// MARK: - The one choke point for presence changes

extension Walker {
    /// Called after ANY presence bit changed. Logs each changed bit (SELFTEST) and runs the one side effect that used to hang off a flag:
    /// bubbles that waited for a recall / release show when it ends.
    func lifeChanged(from old: Life) {
        let now = life
        for (bit, name) in Life.names where old.contains(bit) != now.contains(bit) { Trace.note("life", "\(name)=\(now.contains(bit))") }
        #if SELFTEST
        for (bit, name) in Life.names where old.contains(bit) != now.contains(bit) { WWLog.flag(name, old.contains(bit), now.contains(bit)) }
        #endif
        onPresenceChange?()
        if old.contains(.transitioning), !now.contains(.transitioning) { replayPendingBubbles() }
        // Entering a state that owns the body or the bubbles ends the delays of the gestures, mood holds and short bubbles that were in flight.
        let quiet: [Life] = [.asleep, .parked, .spaceHidden, .suppressed, .transitioning]
        if quiet.contains(where: { !old.contains($0) && now.contains($0) }) { cancelBodyWork(); cancelOverlayWork(); freezeHolds = []; if spriteLayer.speed == 0 { thawLayer() } }
        // Leaving a state that owned the pose (asleep, hidden, parked, transition): once the turn settles, the pose must match the flags.
        if quiet.contains(where: { old.contains($0) && !now.contains($0) }) {
            DispatchQueue.main.async { [weak self] in self?.reconcilePose(why: "life settled") }
        }
    }
}

// MARK: - Reset buddy

extension Walker {
    /// Back to the state a fresh show would be in: transitions voided (the generation moves on), sleep and park flags cleared, bubbles and body work gone,
    /// the window ordered out with its layers reset. The app then lays the bar out again (walking if enabled, or back to bed if it is night).
    func resetBuddy() {
        generation += 1
        for l in spriteLayer.superlayer?.sublayers ?? [] where l.name == "ball" { l.removeFromSuperlayer() }
        resetBody()
        life.subtract([.transitioning, .spawnPending, .asleep, .inBed, .tucking, .stirring, .napTransition, .parked])
        clearMusic(); clearAxis()
        removeWalkAnimations()
        walk = nil; walkID += 1
        currentWidth = -1
        hide()
    }
}
