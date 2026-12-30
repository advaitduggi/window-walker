import AppKit

// MARK: - Body lane: art swaps, gestures, mood holds, hops and layout
extension Walker {
    /// Which mood the buddy is in right now: a brief reaction, else what Claude / a build / a Focus is doing, else walking.
    func desiredPack(sleeping: Bool = false) -> PackState {
        // The buddy wears its walk art while it crosses the bar. The other art belongs to moments when it stands still: asleep,
        // waiting for you (idle), and the short stops for a result (cheer for a passed build, a finished task or the end of a
        // Focus, sad for a failure). Work and dance art are not shown: Claude working, builds and music keep it walking.
        if (sleeping || asleep) && !inBed { return .sleep }
        if claude == .waiting { return chosenState("waiting") ?? .idle }
        if faceOff != nil { return .idle }
        if let t = transientPack, t != .walk, t != .sleep { return t }
        return .walk
    }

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
        let now = CACurrentMediaTime()
        if let l = bodyLease, l.kind == .gesture, l.endsAt > now {   // a gesture is mid-play: the mood waits for it, but never longer than a second
            let wait = l.endsAt - now
            #if SELFTEST
            WWLog.write("body", "\(wait <= 1 ? "wait" : "drop") mood=\(state.rawValue) behind cue=\(l.cue) wait=\(String(format: "%.2f", wait))")
            #endif
            if wait <= 1 { Scheduler.after(wait + 0.02, owner: "body:mood", scope: .body) { [weak self] in self?.holdPack(state, for: seconds) } }
            return
        }
        if state == .cheer, CACurrentMediaTime() - lastCheerAt < 2.5 { return }   // the Hop just played: the cheer mood does not replay it (its bubble shows anyway)
        let cue = bodyBegin(.moodHold, duration: seconds)
        transientPack = state
        syncPack()
        packHold?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.transientPack = nil; self?.syncPack(); self?.bodyEnd(cue, .finished) }
        packHold = work
        Scheduler.after(seconds, owner: "Walker.holdPack", scope: .body, execute: work)
    }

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
        guard window.isVisible, !asleep, !transitioning, claude == .none, packLoader != nil else { return }
        holdPack(mood, for: seconds)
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
        emote(Bubble.heartArt, delay: syncedDelay(.atPeak, fallback: 0.1))
        if !own { holdPack(.cheer, for: 1.6) }
    }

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
        WWLog.write("hop", "key=hop#\(activeCue == 0 ? cueCounter + 1 : activeCue)")
        #endif
        addHop(hop)
    }

    /// A saved size or stand height changed (a studio Save, Sync, the Height slider...): everything cached at the old numbers goes, the animation showing takes
    /// its new size and height, and a walk that mixes in pause pictures is built again (once, however many looks were written).
    func metricsChanged() {
        packCache = nil; restCache = nil
        #if SELFTEST
        defer { onMetricsChanged?() }
        #endif
        if artKey != "walk", let m = metricsProvider?(artKey), m.size != artSize || m.offset != artOffset {
            artSize = m.size; artOffset = m.offset
            layout()
        }
        if idleMix {
            restartWalk()
            if !relayoutPending { relayoutPending = true; DispatchQueue.main.async { [weak self] in self?.relayoutPending = false; self?.layout() } }
        }
    }

    func swapArt(_ new: Sprite, key: String = "walk") {
        Trace.note("art", "swap \(key)")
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
            dropFrameAnimations()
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

    /// Plays one of the pack's own animations (`Hop` for a jump, ...) `times` over in place of a made-up one; false when the pack has none (the caller falls back).
    @discardableResult
    func gesture(_ names: [String], times: Int = 1, waking: Bool = false, event: String? = nil) -> Bool {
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
        if key == "cheer", !waking {
            if artKey == "cheer" || CACurrentMediaTime() - lastCheerAt < 1.5 { return true }   // it just played (or is playing): handled, no second hop
            lastCheerAt = CACurrentMediaTime()
        }
        gestureToken += 1
        let tok = gestureToken
        let once = sp.delays.reduce(0, +) / max(animationRate, 0.01)
        gestureSeconds = once * Double(times)
        let cue = bodyBegin(.gesture, duration: gestureSeconds, peak: gestureSeconds / 2)
        let wait = 0.0   // no waiting for a matching picture: the animation starts at once, straight after the walk's current frame
        Scheduler.after(wait, owner: "Walker.gesture", scope: .body) { [weak self] in
            guard let self, tok == self.gestureToken else { return }
            guard self.window.isVisible, waking || (!self.asleep && !self.transitioning) else { self.bodyEnd(cue, .dropped); return }
            if self.idleMix { self.mixDropped = true }
            self.keepWalkSwap = true; self.swapArt(sp, key: key); self.keepWalkSwap = false
            // Exactly `times` runs, then it holds the last picture until the walk takes over: a late timer can never show the first picture again.
            if let a = self.spriteLayer.animation(forKey: "frames") as? CAKeyframeAnimation, let c = a.copy() as? CAKeyframeAnimation {
                c.repeatCount = Float(times); c.fillMode = .forwards; c.isRemovedOnCompletion = false
                self.spriteLayer.removeAnimation(forKey: "frames")
                self.spriteLayer.add(c, forKey: "gesture#\(cue)")   // named by its cue: cancel / restore remove exactly this one
            }
            self.layout()
            self.moveLiveBubbles()
            Scheduler.after(once * Double(times), owner: "Walker.gesture", scope: .body) { [weak self] in
                guard let self, tok == self.gestureToken else { return }
                guard waking || !self.asleep else { self.bodyEnd(cue, .cancelled); return }
                self.bodyEnd(cue, .finished)
                self.restoreArt()
            }
            // Safety net: if that end timer was lost (cancelled by a hide / wake), the gesture's last picture must not stay frozen in the air.
            Scheduler.after(once * Double(times) + 0.8, owner: "Walker.gestureWatch") { [weak self] in
                guard let self, self.bodyLease == nil || self.bodyLease!.endsAt < CACurrentMediaTime() else { return }
                if self.spriteLayer.speed == 0 { self.battleThaw() }
                guard self.artKey == key, key != "walk", self.transientPack == nil, !self.asleep, !self.transitioning,
                      self.window.isVisible, self.claude != .waiting, self.faceOff == nil else { return }
                self.bodyLease = nil
                self.restoreArt()
            }
        }
        return true
    }

    /// The buddy's side of a battle turn: the first of `names` it has (else a small hop), and a lunge of `lunge` points between `rush` and `back` seconds.
    func battleAct(_ names: [String], lunge: CGFloat = 0, timing t: MoveAnimator.Timing = MoveAnimator.Timing()) {
        lastCheerAt = 0
        if !gesture(names) { hop(5, duration: 0.3) }
        guard lunge != 0, window.isVisible, !reduceMotion, t.total > 0 else { return }
        let a = CAKeyframeAnimation(keyPath: "position.x")
        a.values = [0, 0, lunge, lunge, 0]; a.isAdditive = true
        a.keyTimes = [0, t.rush / t.total, t.hit / t.total, max(t.back, t.hit) / t.total, 1].map { NSNumber(value: min(max($0, 0), 1)) }
        a.duration = t.total
        spriteLayer.add(a, forKey: "lunge")
    }

    /// A hit stop: your buddy's picture holds for a beat. `battleThaw` always follows.
    func battleFreeze() {
        let t = spriteLayer.convertTime(CACurrentMediaTime(), from: nil)
        spriteLayer.speed = 0; spriteLayer.timeOffset = t
    }
    func battleThaw() { spriteLayer.speed = 1; spriteLayer.timeOffset = 0; spriteLayer.beginTime = 0 }

    /// Hit: a three-step shake. Attacking hard: a short swell. Dodging: a hop aside.
    func battleShake() {
        guard window.isVisible, !reduceMotion else { return }
        let a = CAKeyframeAnimation(keyPath: "position.x")
        a.values = [4, -3, 2, 0]; a.isAdditive = true; a.duration = 0.18; a.calculationMode = .discrete
        spriteLayer.add(a, forKey: "shake")
    }
    func battleSwell() {
        guard window.isVisible, !reduceMotion else { return }
        let face: CGFloat = spriteLayer.transform.m11 < 0 ? -1 : 1
        let a = CAKeyframeAnimation(keyPath: "transform")   // the whole matrix (never one scale axis: the flip would turn it upside down)
        a.values = [NSValue(caTransform3D: CATransform3DMakeScale(face * 1.15, 1.15, 1))]; a.duration = 0.16
        spriteLayer.add(a, forKey: "swell")
    }
    func battleDodge(aside: CGFloat) {
        guard window.isVisible, !reduceMotion else { return }
        hop(7, duration: 0.35)
        let a = CAKeyframeAnimation(keyPath: "position.x")
        a.values = [0, aside, aside, 0]; a.keyTimes = [0, 0.25, 0.75, 1]; a.isAdditive = true; a.duration = 0.6
        spriteLayer.add(a, forKey: "dodge")
    }

    /// Back to the art the current mood calls for (after a gesture).
    func restoreArt() {
        keepWalkSwap = !mixDropped; mixDropped = false; defer { keepWalkSwap = false }
        if packArtShown { let w = packState; packState = w == .walk ? .idle : .walk; syncPack() }
        else if let b = baseSprite { swapArt(b) }
        if window.isVisible, !transitioning, !asleep { layout() }
        moveLiveBubbles()
    }

    /// A recall / release / wake-up that never reports back (its completion was lost) must not leave the buddy stranded: after `s` seconds
    /// the transition is cleared and the walk rebuilt. One one-shot timer per transition.
    func watchTransition(_ g: Int, after s: Double) {
        Scheduler.after(s, owner: "Walker.watchTransition") { [weak self] in
            guard let self, g == self.generation, self.transitioning else { return }
            txBegin(); CATransaction.setDisableActions(true)   // the repair and the layout reach the screen together
            self.transitioning = false
            self.resetSpriteLayer()
            self.currentWidth = -1; self.lastFrame = .null
            self.layout()
            txCommit()
        }
    }

    func hop(_ height: CGFloat, duration: Double) {
        // Several things fire together around a click on the ball (the "!", the app activation's curious "?"): one hop, not two. The bubbles still show.
        let now = CACurrentMediaTime()
        guard now - lastHopAt > 1.5 else { return }
        if let l = bodyLease, l.kind == .gesture, l.endsAt > now {
            #if SELFTEST
            WWLog.write("body", "drop hop behind cue=\(l.cue)")
            #endif
            return
        }
        lastHopAt = now
        if gesture(["Hop"], event: "notice") { return }
        let hop = CAKeyframeAnimation(keyPath: "position.y")
        hop.values = [0, height, 0]
        hop.keyTimes = [0, 0.4, 1]
        hop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        hop.isAdditive = true
        hop.duration = duration
        addHop(hop)
    }

    func layout() {
        #if SELFTEST
        if WWLog.snapshot == nil { WWLog.snapshot = { [weak self] in self?.bubbleSnapshot() ?? "" } }
        if WWLog.presenceProbe == nil { WWLog.presenceProbe = { [weak self] in self?.presence ?? .hidden } }
        WWLog.write("layout", "tx=\(txDepth) transitioning=\(transitioning)"); defer { WWLog.checkBubbles() }
        #endif
        txBegin()   // window frame, stage, picture and walk change together: one commit
        layoutBody()
        txCommit()
        onPresenceChange?()   // the window may have just been shown or hidden
        if txDepth == 0 { CATransaction.flush() }   // the window server moves the window now: send the layers right away too. Inside an outer transaction (swap / recall hand-over) a flush would commit its half-finished state: the outermost commit sends everything at once
    }

    func layoutBody() {
        #if SELFTEST
        WWLog.write("layoutBody", "winH=\(Int(stageFrame.height)) winY=\(Int(stageFrame.minY)) visible=\(window.isVisible)")
        #endif
        if suppressed { if !transitioning { hide() }; return }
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
        if window.isVisible, !asleep, !transitioning, walk == nil, holdPoint == nil, claude != .waiting, faceOff == nil, !standsForMood, spriteLayer.animation(forKey: "walk") == nil {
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
            if !spawnPending, !reduceMotion {   // any other re-show (fullscreen exit, space change, wake, meeting end): the surface may still hold the last pose, so show it invisible and opaque once this commit is out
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

// MARK: - Sprite replaced
extension Walker {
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
}

extension Walker {
    /// How the rest of the app asks the body lane to lay the buddy out again.
    func requestLayout() { layout() }
}

extension Walker {
    /// The saved size and stand height of an animation: the only reader of `metricsProvider` outside this lane is none.
    func bodyMetrics(_ key: String) -> (size: CGFloat, offset: CGFloat)? { metricsProvider?(key) }
}

// MARK: - Pause pictures
extension Walker {
    /// Every picture is put on one canvas at the size and stand height the studio gave its animation (`Sprite.placed`), whole (see below), so the layer
    /// never stretches an animation sized for another canvas (Attack at 1.6x the walk) into the walk's bounds.
    func restSprites() -> [Sprite] {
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
}

// MARK: - The arbiter: one lease for the art the body shows

extension Walker {
    /// Takes the body lease for the running cue (or a fresh id). A lease already held is preempted (its id is ended first), so a newer cue of
    /// the same or higher kind supersedes the older one; additive hops never take it.
    @discardableResult
    func bodyBegin(_ kind: BodyKind, duration: Double, peak: Double? = nil) -> CueID {
        let cue = overlayCue()
        let now = CACurrentMediaTime()
        if let old = bodyLease, old.cue != cue { bodyEnd(old.cue, .preempted) }
        bodyLease = BodyLease(cue: cue, kind: kind, startedAt: now, peakAt: now + (peak ?? duration / 2), endsAt: now + duration)
        Trace.note("body", "start cue=\(cue) \(kind) \(String(format: "%.2f", duration))s")
        #if SELFTEST
        WWLog.write("body", "start cue=\(cue) kind=\(kind) ends=\(String(format: "%.2f", duration))")
        #endif
        return cue
    }

    /// The cue's body half is over. Only the cue that holds the lease frees it (a late callback of a preempted cue does nothing).
    func bodyEnd(_ cue: CueID, _ why: CueEnd) {
        guard bodyLease?.cue == cue else { return }
        bodyLease = nil
        Trace.note("body", "end cue=\(cue) \(why.rawValue)")
        #if SELFTEST
        WWLog.write("body", "end cue=\(cue) reason=\(why.rawValue)")
        #endif
    }
}

// MARK: - Timing a bubble to the body

extension Walker {
    /// When a bubble should start so it lines up with the body's own animation: at its peak or after it ends, from the times the lease reports.
    /// With no body running (or `.atStart` / `.span`) the caller's hand-tuned `fallback` stands. Never later than 4 s.
    func syncedDelay(_ sync: CueSync, fallback: Double) -> Double {
        let now = CACurrentMediaTime()
        guard let l = bodyLease, l.endsAt > now else { return fallback }
        switch sync {
        case .atPeak: return min(max(0, l.peakAt - now), 4)
        case .afterEnd: return min(l.endsAt - now + 0.05, 4)
        case .atStart, .span: return fallback
        }
    }
}

// MARK: - Cancelling the body's work

extension Walker {
    /// The buddy is going to sleep, is parked / hidden or starts a recall / release: every pending gesture, mood-hold and hop of the body stops with it.
    /// The lease ends as cancelled; a gesture's or mood's art is put back (after this turn, and not while asleep or in a transition, which own the art).
    /// One hop at a time, as before (the old fixed key replaced the previous hop): the key carries the cue id, so `cancelBodyWork` can remove it.
    func addHop(_ hop: CAAnimation) {
        for k in spriteLayer.animationKeys() ?? [] where k.hasPrefix("hop#") { spriteLayer.removeAnimation(forKey: k) }
        spriteLayer.add(hop, forKey: "hop#\(overlayCue())")
        Trace.note("hop", "hop#\(overlayCue())")
    }

    func cancelBodyWork() {
        Scheduler.cancel(.body)
        gestureToken += 1
        let inFlight = bodyLease != nil || transientPack != nil || packHold != nil
        packHold?.cancel(); packHold = nil
        if let l = bodyLease { bodyEnd(l.cue, .cancelled) }
        for k in spriteLayer.animationKeys() ?? [] where k.hasPrefix("hop#") { spriteLayer.removeAnimation(forKey: k) }
        guard inFlight else { return }
        transientPack = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.asleep, !self.transitioning, self.bodyLease == nil else { return }
            if self.packArtShown || self.artKey != "walk" { self.restoreArt() }
        }
    }
}

// MARK: - Reset buddy

extension Walker {
    /// "Reset buddy": nothing in flight survives. Leases, timers, the overlay slot, borrowed icons and the pictures cached for this buddy go; the art goes back
    /// to the walk's. The caller hides and shows the window (`PresenceMachine.resetBuddy`). Saved looks, settings and stats are not touched here.
    func resetBody() {
        cancelBodyWork(); cancelOverlayWork()
        bodyLease = nil
        gestureToken += 1
        packHold?.cancel(); packHold = nil
        transientPack = nil
        pendingCues = []
        overlay = nil
        iconSwaps = [:]
        removeBadge()
        clearPauseBubbles()
        idleMix = false
        packCache = nil; restCache = nil
        SpriteCache.shared.clear()
        packState = .walk; packArtShown = false
        if let b = baseSprite { swapArt(b) }
    }
}

extension Walker {
    /// The window is going away: if a gesture's picture is still the art (its end was cancelled) the walk's picture goes back, with no layout (the next show rebuilds the walk).
    func restoreWalkArtWhenHidden() {
        guard artKey != "walk", bodyLease == nil, !asleep, let b = baseSprite else { return }
        swapArt(b)
    }
}
