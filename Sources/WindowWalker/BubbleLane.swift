import AppKit

// MARK: - Bubble lane: the only code that builds, moves, swaps and removes bubble layers
extension Walker {
    /// Where a bubble sits in the sprite layer's coordinates: top of what is visible (sprites taller than the bar are
    /// clipped at the screen top), tail over the middle, plus the user's nudge. Every bubble mirrors with the sprite (Flip Direction and each turn), about the sprite's vertical axis.
    func bubbleSpot() -> CGPoint {
        CGPoint(x: spriteLayer.bounds.width / 2 + baseEffDX, y: bubbleBaseY + bubbleDY)   // (the layer's centre: it may be wider than the picture, see canvasWidth) mirrored with the sprite, offset included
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

    func makeBubble(_ art: BubbleArt?) -> Bub {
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

    func glyphOf(_ holder: CALayer) -> CALayer? { holder.sublayers?.first?.sublayers?.last }

    /// The bubble's glyph is never mirrored (it must not read backwards): the same flip timeline as the axis layer's cancels the
    /// axis's mirroring of it, while the frame keeps the mirroring (the tail swaps sides).
    func keepUpright(_ b: CALayer, _ t: Track) {
        b.transform = CATransform3DMakeScale(t.flipV[0], 1, 1)
        let a = CAKeyframeAnimation(keyPath: "transform.scale.x")
        a.values = t.flipV
        a.keyTimes = t.flipKeys
        a.duration = t.period
        a.repeatCount = t.once ? 1 : .infinity
        if t.once { a.fillMode = .forwards; a.isRemovedOnCompletion = false }
        b.add(a, forKey: "upright")
    }

    func showSample() {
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

    /// The new song's picture pops on the music bubble that is already up, in place, for 2.5 s; then the bubble goes back to its cover or notes. No second
    /// bubble, no saved-animation copies, no walk rebuild. With no music bubble (priority, asleep, hidden) nothing happens.
    func songCover(_ art: BubbleArt?) {
        guard let art, let holder = musicBubble, let glyph = glyphOf(holder) else { return }
        let cue = overlayCue()
        overlayBegin(cue, .songCover, art: art, until: CACurrentMediaTime() + 2.5, host: ObjectIdentifier(holder), state: .swapped)
        if holder.isOverlayName { holder.name = "bubble#\(cue)" }   // it was wearing an older overlay's icon: the new cue owns the bubble now
        noActions { glyph.removeAnimation(forKey: "notes"); glyph.contents = art.glyph }
        let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.7, 1.2, 1]; pop.keyTimes = [0, 0.5, 1]; pop.duration = 0.2
        holder.sublayers?.first?.add(pop, forKey: "songPop")
        Scheduler.after(2.5, owner: "Walker.songCover", scope: .overlay) { [weak self] in   // one-shot
            guard let self, self.overlay?.cue == cue else { return }   // a later overlay carries on
            self.overlayEnd(cue, .finished)
            if let h = self.musicBubble, let g = self.glyphOf(h) { self.noActions { self.applyMusicGlyph(g) } }
        }
    }

    /// A layout rebuilt the music bubble during the pop: the new one shows the song's picture for what is left of the 2.5 s.
    func reapplySongPop() {
        guard let p = overlay, p.kind == .songCover else { return }
        guard CACurrentMediaTime() < p.until else { overlayEnd(p.cue, .expired); return }
        guard let h = musicBubble, ObjectIdentifier(h) != p.host, let g = glyphOf(h) else { return }
        overlay?.host = ObjectIdentifier(h)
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

    func clearPauseBubbles() {
        pauseBubbles.forEach { dropSwap($0); $0.removeFromSuperlayer() }
        pauseBubbles = []
    }

    /// While wandering, a speech bubble ("…" mostly, sometimes "?") shows above the sprite during each pause. They are
    /// layers riding the same keyframe timeline as the walk (not children of the sprite, so "?" is never mirrored).
    func addPauseBubbles(legs: [Leg], track: Track) {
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

    func announce(_ tag: String?, _ tier: BubbleTier, after delay: Double) {
        guard let onBubble else { return }
        if delay > 0 { Scheduler.after(delay, owner: "Walker.announce") { onBubble(tag, tier) } } else { onBubble(tag, tier) }
    }

    /// The tier rules for one-shot bubbles (see `BubbleTier`).
    func admit(_ tier: BubbleTier, delay: Double, duration: Double) -> Bool {
        let now = CACurrentMediaTime()
        if now < badgeEnd, tier < badgeTier { return false }
        if tier == .quiet, now - lastLoudAt < 1 { return false }
        if tier >= .normal { lastLoudAt = now }
        badgeTier = tier
        badgeEnd = now + delay + duration
        return true
    }

    /// The pixel-art "!" bubble above the sprite's head (tail pointing down at it). `delay` waits for a pose change to finish.
    func puffBadge(_ art: BubbleArt? = Bubble.exclaimArt, delay: Double = 0, facing: CGFloat? = nil, duration d: Double = 1, cue: CueID? = nil) {
        let cue = cue ?? overlayCue()
        let d = max(d, 1)   // a quick bubble stays up at least a second
        badge?.removeFromSuperlayer()
        guard let art else { if let o = overlay, o.kind == .badge { overlayEnd(o.cue, .cancelled) }; return }
        if transitioning { pendingCues = [PendingBubble(cue: cue, art: art, facing: facing, duration: d, expires: CACurrentMediaTime() + 4)]; return }   // never over a ball that is rolling somewhere else: it shows once the buddy has appeared
        // Only one bubble at a time: with another one showing (Claude, a build, Focus, music, a pause) its icon is swapped for this one's and put back after.
        if let host = persistentBubble(), !pauseBubbles.contains(host) { swapIcon(of: host, to: art, delay: delay, duration: d, cue: cue); return }
        let bub = makeBubble(art)
        let b = bub.holder, inner = bub.inner
        badgeScale = bubbleScale
        b.position = bubbleSpot()
        bub.glyph.transform = CATransform3DMakeScale(facing ?? facingSign(), 1, 1)   // the frame and position mirror with the sprite; the glyph does not
        b.opacity = 0
        spriteLayer.addSublayer(b)
        b.name = "bubble#\(cue)"
        badge = b
        overlayBegin(cue, .badge, art: art, until: CACurrentMediaTime() + delay + d, host: nil, state: .popping)

        let begin = b.convertTime(CACurrentMediaTime(), from: nil) + delay
        let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.3, 1.25, 1]; pop.keyTimes = [0, 0.5, 1]; pop.duration = 0.2
        let life = CAKeyframeAnimation(keyPath: "opacity"); life.values = [0, 1, 1, 0]; life.keyTimes = [0, 0.1 / d, 1 - 0.25 / d, 1].map { NSNumber(value: $0) }; life.duration = d
        for a in [pop, life] { a.beginTime = begin; a.fillMode = .backwards }
        // The longer-lived bubble (Claude, Focus, music, a wander pause) steps aside while this one shows, then returns.
        let away = CAKeyframeAnimation(keyPath: "transform.scale")
        away.values = [1, 0, 0, 1]; away.keyTimes = [0, 0.1 / d, 1 - 0.15 / d, 1].map { NSNumber(value: $0) }; away.duration = d; away.beginTime = begin; away.fillMode = .backwards
        txBegin()
        CATransaction.setCompletionBlock { [weak self] in b.removeFromSuperlayer(); self?.overlayEnd(cue, .finished) }
        for l in ([claudeBubble, buildBubble, focusBubble, awakeBubble, musicBubble, musicNotes] + pauseBubbles.map { Optional($0) }).compactMap({ $0 }) { l.add(away, forKey: "away") }
        inner.add(pop, forKey: "pop")
        b.add(life, forKey: "life")
        txCommit()
    }

    func persistentBubble() -> CALayer? {
        ([claudeBubble, buildBubble, focusBubble, musicBubble] + pauseBubbles.map { Optional($0) }).compactMap { $0 }.first { $0.superlayer != nil }
    }

    /// After a walk rebuild the long-lived bubble is new and shows its own icon again: put the quick one back on it for what is left of its time.
    func reapplyQuickIcon() {
        guard let q = overlay, q.kind == .swap else { return }
        guard CACurrentMediaTime() < q.until else { overlayEnd(q.cue, .expired); return }
        guard let h = persistentBubble(), !h.isOverlayName, let inner = h.sublayers?.first, let frame = inner.sublayers?.first, let glyph = inner.sublayers?.last, frame !== glyph else { return }
        noActions {
            for k in glyph.animationKeys() ?? [] { if (glyph.animation(forKey: k) as? CAPropertyAnimation)?.keyPath == "contents" { glyph.removeAnimation(forKey: k) } }
            frame.contents = q.art.frame; glyph.contents = q.art.glyph
            h.name = "bubble#\(q.cue)"
            musicNotes?.isHidden = true   // the drifting notes belong to the music bubble: while another bubble shows, they stay away
        }
    }

    func swapIcon(of holder: CALayer, to art: BubbleArt, delay: Double, duration d: Double, cue: CueID? = nil) {
        let qt = cue ?? overlayCue()
        overlayBegin(qt, .swap, art: art, until: CACurrentMediaTime() + delay + d, host: ObjectIdentifier(holder), state: .swapped)
        Scheduler.after(delay + d + 0.05, owner: "Walker.swapIcon", scope: .overlay) { [weak self] in   // the bubble was rebuilt meanwhile: rebuild once more so its own icon returns
            guard let self, self.overlay?.cue == qt else { return }
            self.musicNotes?.isHidden = false
            if self.persistentBubble()?.isOverlayName == true { self.restartWalk(); self.layout() }   // the bubble gets its own icon (and name) back before the slot is freed
            self.overlayEnd(qt, .finished)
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
            holder.name = "bubble#\(qt)"
            self.musicNotes?.isHidden = true
            txCommit()
            let pop = CAKeyframeAnimation(keyPath: "transform.scale"); pop.values = [0.7, 1.2, 1]; pop.keyTimes = [0, 0.5, 1]; pop.duration = 0.2
            inner.add(pop, forKey: "swapPop")
            Scheduler.after(d, owner: "Walker.swapIcon", scope: .overlay) { [weak self, weak holder] in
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
        if delay > 0 { Scheduler.after(delay, owner: "Walker.swapIcon", scope: .overlay, apply) } else { apply() }   // no delay: instant, not on the next turn
    }

    /// The animation changed: the bubble that is showing keeps its drawing and only moves / resizes to the new animation's nudge.
    /// Puts the walk-following bubbles at their spot (the walk's, whichever art shows; a custom variation's own nudge).
    func restandBubbles() {
        let p = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        for b in pauseBubbles { b.position = p }
        musicBubble?.position = p; claudeBubble?.position = p; buildBubble?.position = p
        musicNotes?.position = CGPoint(x: effDX + (bubbleFlip ? -14 : 14), y: bubbleBaseY + bubbleDY + 4)
    }

    func moveLiveBubbles() {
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
    func restyle(_ holder: CALayer) {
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
}

// MARK: - Persistent bubbles (base slot): Claude, build, Focus, music, Stay Awake
extension Walker {
    /// The tool Claude is using changed while it keeps working: swap the bubble's icon in place (no walk rebuild).
    func setClaudeTool(_ tool: ClaudeTool?) {
        guard claude == .working, tool != claudeTool else { return }
        claudeTool = tool
        guard let b = claudeBubble, let glyph = glyphOf(b), let arts = workArts() else { return }
        glyph.contents = arts.a.glyph
        glyph.removeAnimation(forKey: "pulse")
        glyph.add(workPulse(arts.a, arts.b), forKey: "pulse")
    }

    func clearClaude() {
        dropSwap(claudeBubble); claudeBubble?.removeFromSuperlayer(); claudeBubble = nil
        for k in ["attention", "cheer"] { spriteLayer.removeAnimation(forKey: k) }
    }

    /// The Claude bubble over the sprite's head (pixel spark): pulsing while it works, spark + "?" while it waits for you
    /// (the sprite stands still and hops for attention), spark + check for a few seconds when it is done (with a cheer).
    func addClaude(_ t: Track) {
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

    func addStayAwake(_ t: Track) {
        guard stayAwakeLook, !asleep, !Reaction.allCases.contains(where: { isActive($0) }), let parent = axis(t) else { return }
        let art = Bubble.boltArt
        let bub = makeBubble(art)
        bub.holder.position = CGPoint(x: effDX, y: bubbleBaseY + bubbleDY)
        keepUpright(bub.glyph, t)
        parent.addSublayer(bub.holder)
        awakeBubble = bub.holder
    }

    func clearBuild() { dropSwap(buildBubble); buildBubble?.removeFromSuperlayer(); buildBubble = nil }

    /// While a build runs: the tool's badge and a hammer that rises and falls (two frames), over the sprite's head.
    func addBuild(_ t: Track) {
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

    func clearFocus() {
        dropSwap(focusBubble); focusBubble?.removeFromSuperlayer(); focusBubble = nil
        awakeBubble?.removeFromSuperlayer(); awakeBubble = nil
    }

    /// The hourglass over the sprite's head while a Focus runs (two frames, the sand falls).
    func addFocus(_ t: Track) {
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

    /// With an album cover in the bubble the notes come back as three ♪ ♫ ♪ drifting up beside it, like the sleeping z's. They hang
    /// from the same axis layer as the bubble (so they sit on the bubble's side and move with the walk); each glyph is kept upright.
    func syncMusicNotes() {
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

    func clearMusic() {
        dropSwap(musicBubble); if let o = overlay, o.kind == .songCover { overlayEnd(o.cue, .cancelled) }
        musicBubble?.removeFromSuperlayer(); musicBubble = nil
        musicNotes?.removeFromSuperlayer(); musicNotes = nil; musicTrack = nil
        spriteLayer.removeAnimation(forKey: "jiggle")
    }

    /// While music plays: the sprite jiggles slightly left and right, a speech bubble over its head alternates between a
    /// single note and a beamed pair. All render-server animations; the bubble is a window layer following the walk (not a
    /// sprite child, so it is never mirrored).
    func addMusic(track: Track) {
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
}

// MARK: - Badge removal
extension Walker {
    func removeBadge() { badge?.removeFromSuperlayer(); badge = nil }
}

// MARK: - The overlay slot

extension Walker {
    /// The id the next short bubble belongs to: the cue whose handler is running, else a fresh one (a bubble not started through `handle`).
    func overlayCue() -> CueID {
        if activeCue != 0 { return activeCue }
        cueCounter += 1
        return cueCounter
    }

    /// Takes the one overlay slot. A bubble that was in it is superseded: its id is cancelled first.
    func overlayBegin(_ cue: CueID, _ kind: OverlayKind, art: BubbleArt, until: CFTimeInterval, host: ObjectIdentifier?, state: OverlayState) {
        if let old = overlay, old.cue != cue {
            #if SELFTEST
            WWLog.write("overlay", "cancel cue=\(old.cue) kind=\(old.kind.rawValue) by=\(cue)")
            #endif
        }
        if let old = overlay, old.cue != cue { Trace.note("overlay", "cue \(old.cue) superseded by \(cue)") }
        overlay = OverlaySlot(cue: cue, kind: kind, art: art, until: until, host: host, state: state)
        Trace.note("overlay", "start cue=\(cue) \(kind.rawValue) \(state.rawValue) tag=\(art.tag ?? "-")")
        #if SELFTEST
        WWLog.write("overlay", "start cue=\(cue) kind=\(kind.rawValue) state=\(state.rawValue)")
        #endif
    }

    /// Frees the slot, but only for the cue that holds it (a late timer of a superseded bubble does nothing).
    func overlayEnd(_ cue: CueID, _ why: CueEnd) {
        guard overlay?.cue == cue else { return }
        overlay = nil
        Trace.note("overlay", "end cue=\(cue) \(why.rawValue)")
        #if SELFTEST
        WWLog.write("overlay", "end cue=\(cue) reason=\(why.rawValue)")
        #endif
    }

    /// Bubbles that waited for a recall / release to end: the ones that have not expired show now.
    func replayPendingBubbles() {
        let waiting = pendingCues
        pendingCues = []
        guard window.isVisible, !asleep else { return }
        let now = CACurrentMediaTime()
        for q in waiting {
            if q.expires > now { puffBadge(q.art, facing: q.facing, duration: q.duration, cue: q.cue) }
            else {
                #if SELFTEST
                WWLog.write("overlay", "end cue=\(q.cue) reason=expired")
                #endif
            }
        }
    }
}

// MARK: - Cancelling the overlay's work

extension CALayer {
    /// Overlay bubble layers (and a persistent bubble that wears a borrowed icon) are named `bubble#<cue id>`.
    var isOverlayName: Bool { name?.hasPrefix("bubble#") == true }
    var overlayCueID: CueID? { name.flatMap { $0.hasPrefix("bubble#") ? CueID($0.dropFirst(7)) : nil } }
}

extension Walker {
    /// The buddy sleeps, is hidden or starts a ball: the short bubble's delays stop, its slot is freed, a borrowed icon goes back to its owner.
    func cancelOverlayWork() {
        Scheduler.cancel(.overlay)
        cancelBeats(why: "overlay work cancelled")
        let kind = overlay?.kind
        if badge != nil { removeBadge() }
        if let o = overlay { overlayEnd(o.cue, .cancelled) }
        iconSwaps = [:]
        if kind == .songCover, let h = musicBubble, let g = glyphOf(h) { noActions { applyMusicGlyph(g) } }
        musicNotes?.isHidden = false
        if persistentBubble()?.isOverlayName == true {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.asleep, !self.transitioning, self.persistentBubble()?.isOverlayName == true else { return }
                self.restartWalk()
                if self.window.isVisible { self.layout() }
            }
        }
    }
}
