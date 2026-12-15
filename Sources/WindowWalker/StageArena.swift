import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    // MARK: What the Pokémon has

    var variants: [PackState: String] { path.map { packVariants(of: $0) } ?? [:] }
    var extras: [String: String] { app.packExtras(for: path) }

    /// The file of an animation: a mood's own file, or an extra's (`x:<Name>`); nil when the Pokémon has none.
    func file(_ k: String) -> String? {
        guard let path else { return nil }
        if k.hasPrefix("x:") { return extras[String(k.dropFirst(2))] }
        guard let s = PackState(rawValue: k) else { return nil }
        return s == .walk ? path : variants[s]
    }

    /// Plain sprites only have a walk picture (and can "sleep" lying on their side); packs have what they have.
    func has(_ k: String) -> Bool {
        if k == "walk" { return path != nil }
        if k == "sleep", variants.isEmpty { return path != nil }
        return file(k) != nil
    }

    var buddyName: String { path.map { spriteDisplayName($0) } ?? "BUDDY" }

    /// The size and stand height of the Pokémon shown: the bar's live values when it is the one on the bar, else its own saved ones.
    func loadBarSettings() {
        groupKeys = []; syncBase = nil; customStaged = []; autoStaged = []; lookUndo = []; lookRedo = []; lastPush = nil; bubbleEditedKeys = []; bubbleUncustom = []
        reloadCaches()
        eventDraft = app.eventChoices(for: path); rebuildEvents()
        looks = [:]; dirtyLooks = []; faceEdited = []
        for (k, d) in app.variantLooks(for: path) { looks[k] = Look(size: d[0], offset: d[1], bx: d[2], by: d[3], bs: d[4], face: d.count > 5 ? Int(d[5]) : 7, flip: d.count > 6 && d[6] > 0, dx: d.count > 7 ? d[7] : 0) }
        if looks["walk"] != nil { looks["walk"]?.face = app.walkRow(for: path) }   // the bar's walking angle is the truth for the walk
        applyLook(lookFor(key))
    }

    func loadSpeeds() { speeds = app.animationSpeeds(for: path) }

    func paintArena() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        arena.sublayers = nil
        let w = arena.bounds.width, h = arena.bounds.height
        let sky = CAGradientLayer()   // striped sky, hard edges like the old scenes; its time of day follows the app's sleep window
        sky.frame = arena.bounds
        var cols: [CGColor] = [], locs: [NSNumber] = []
        let n = 9
        let phase = app.skyPhase()
        skyShown = phase
        for i in 0..<n {
            let f = CGFloat(i) / CGFloat(n), odd = i % 2 == 1
            let c: NSColor
            switch phase {
            case .day: c = NSColor(srgbRed: odd ? 0.40 : 0.46, green: (odd ? 0.68 : 0.74) - 0.08 * f, blue: 0.95, alpha: 1)
            case .dusk: c = odd ? NSColor(srgbRed: 0.90, green: 0.45 - 0.1 * f, blue: 0.27, alpha: 1) : NSColor(srgbRed: 0.95, green: 0.62 - 0.1 * f, blue: 0.32, alpha: 1)
            case .night: c = NSColor(srgbRed: (odd ? 0.10 : 0.13) + 0.04 * f, green: (odd ? 0.11 : 0.14) + 0.03 * f, blue: (odd ? 0.28 : 0.33) + 0.06 * f, alpha: 1)
            case .dawn: c = odd ? NSColor(srgbRed: 0.92, green: 0.55 + 0.1 * f, blue: 0.62, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.72 + 0.08 * f, blue: 0.66, alpha: 1)
            }
            cols += [c.cgColor, c.cgColor]; locs += [NSNumber(value: Double(f)), NSNumber(value: Double(f + 1 / CGFloat(n)))]
        }
        sky.colors = cols; sky.locations = locs
        sky.startPoint = CGPoint(x: 0.1, y: 0); sky.endPoint = CGPoint(x: 0.4, y: 1)
        arena.addSublayer(sky)
        if phase == .night {   // a few pixel stars and a crescent moon
            for i in 0..<14 {
                let l = CALayer(); let sz: CGFloat = i % 4 == 0 ? 3 : 2
                l.frame = CGRect(x: w * (0.06 + 0.88 * CGFloat((i * 37) % 100) / 100), y: (h - groundH) * 0.5 * CGFloat((i * 53) % 100) / 100 + 10, width: sz, height: sz)
                l.backgroundColor = NSColor(white: 1, alpha: 0.85).cgColor; arena.addSublayer(l)
            }
        }
        if phase != .dusk {
            let d: CGFloat = 20, body = CALayer()
            body.frame = CGRect(x: w * 0.66, y: phase == .dawn ? (h - groundH) * 0.42 : 18, width: d, height: d)
            body.cornerRadius = d / 2
            body.backgroundColor = (phase == .night ? NSColor(srgbRed: 0.96, green: 0.95, blue: 0.82, alpha: 1) : NSColor(srgbRed: 1, green: 0.93, blue: 0.55, alpha: 1)).cgColor
            arena.addSublayer(body)
            if phase == .night { let bite = CALayer(); bite.frame = body.frame.offsetBy(dx: 6, dy: -3); bite.cornerRadius = d / 2; bite.backgroundColor = NSColor(srgbRed: 0.14, green: 0.16, blue: 0.38, alpha: 1).cgColor; arena.addSublayer(bite) }
        }
        let ground = CALayer()
        ground.frame = CGRect(x: 0, y: h - groundH, width: w, height: groundH)
        ground.backgroundColor = NSColor(srgbRed: 0.45, green: 0.30, blue: 0.22, alpha: 0.55).cgColor
        arena.addSublayer(ground)
        let cx = w * 0.5, cy = floorY, pw = w * Self.diskFrac, ph = pw * 0.30
        func e(_ dy: CGFloat, _ k: CGFloat, _ c: NSColor) {
            let l = CAShapeLayer()
            l.path = CGPath(ellipseIn: CGRect(x: cx - pw * k / 2, y: cy + dy - ph * k / 2, width: pw * k, height: ph * k), transform: nil)
            l.fillColor = c.cgColor; arena.addSublayer(l)
        }
        e(6, 1, NSColor(srgbRed: 0.28, green: 0.38, blue: 0.22, alpha: 1))
        e(0, 1, NSColor(srgbRed: 0.93, green: 0.95, blue: 0.80, alpha: 1))
        e(0, 0.92, NSColor(srgbRed: 0.45, green: 0.68, blue: 0.30, alpha: 1))
        e(-1, 0.7, NSColor(srgbRed: 0.55, green: 0.78, blue: 0.36, alpha: 1))
        installDial()
        // The menu bar canvas: a glass strip standing on the platform, exactly the part of the screen the buddy's window shows (the bar's
        // height plus the two points it reaches below), at the one scale everything in the picture uses. What is cut off here is cut off there.
        let k = Self.bubbleK, ch = barPt * k
        // The box spans the platform disk's width and runs down to the disk's bottom (the buddy may overlap what lies below the bar); the
        // buddy's feet and the 1:1 scale stay tied to the bar's own bottom edge, marked by the thin line inside.
        let dw = w * Self.diskFrac, diskBottom = floorY + 6 + dw * 0.30 / 2
        canvas.sublayers = nil
        canvas.removeFromSuperlayer()
        canvas.frame = CGRect(x: (w - dw) / 2, y: floorY + 8 - ch, width: dw, height: diskBottom - (floorY + 8 - ch))
        canvas.cornerRadius = 0   // no side borders: the strip is the bar running on past the stage, so a wide move never crosses an edge
        updateCanvasMask()
        arena.addSublayer(canvas)
        spriteLayer.removeFromSuperlayer(); bubbleLayer.removeFromSuperlayer()
        canvas.addSublayer(spriteLayer); canvas.addSublayer(bubbleLayer)
        bubbleLayer.isHidden = tab != 1
        if priEditing { canvas.isHidden = true }
        if editing { canvas.isHidden = true; arena.addSublayer(spriteLayer) }   // the frame editor keeps the picture on the stage itself
        let glass = CAGradientLayer()   // the bar's glass: dark in the middle, fading to nothing at both sides
        glass.frame = canvas.bounds
        glass.colors = [NSColor(white: 0.08, alpha: 0).cgColor, NSColor(white: 0.08, alpha: 0.38).cgColor, NSColor(white: 0.08, alpha: 0.38).cgColor, NSColor(white: 0.08, alpha: 0).cgColor]
        glass.locations = [0, 0.16, 0.84, 1]; glass.startPoint = CGPoint(x: 0, y: 0.5); glass.endPoint = CGPoint(x: 1, y: 0.5)
        canvas.insertSublayer(glass, at: 0)
        barGlass = glass
        let edge = CALayer()   // where the menu bar really ends: a dashed warm line with a soft glow and a small tag, only with the window guide on
        let ey = (barPt - 2) * k
        edge.frame = CGRect(x: 0, y: ey - 8, width: canvas.bounds.width, height: 16)
        let line = CAShapeLayer()
        let lp = CGMutablePath(); lp.move(to: CGPoint(x: 6, y: 8)); lp.addLine(to: CGPoint(x: canvas.bounds.width - 6, y: 8))
        line.path = lp; line.strokeColor = NSColor(srgbRed: 1, green: 0.88, blue: 0.45, alpha: 0.95).cgColor; line.lineWidth = 1.5
        line.lineDashPattern = [6, 4]; line.lineCap = .round
        line.shadowColor = NSColor(srgbRed: 1, green: 0.8, blue: 0.2, alpha: 1).cgColor; line.shadowOpacity = 0.8; line.shadowRadius = 3; line.shadowOffset = .zero
        edge.addSublayer(line)
        let etag = CATextLayer(); etag.string = "MENU BAR ENDS"; etag.fontSize = 8; etag.font = NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy)
        etag.foregroundColor = NSColor(srgbRed: 1, green: 0.92, blue: 0.6, alpha: 1).cgColor; etag.contentsScale = 2; etag.alignmentMode = .center
        etag.frame = CGRect(x: (canvas.bounds.width - 120) / 2, y: 12, width: 120, height: 10)   // centred, just under the dashes
        edge.addSublayer(etag)
        edge.mask = Self.sideFade(CGRect(x: 0, y: -40, width: edge.bounds.width, height: edge.bounds.height + 80))   // taller than the line: the label hangs below it and must not be cut
        canvas.insertSublayer(edge, above: glass)   // under the buddy and the bubble: they may overlap the line
        barEdge = edge
        frameLine = CAShapeLayer()
        // Only the top and the bottom of the strip are drawn (the bar's top edge and the platform's), fading out toward the sides: there are no side borders.
        let fp = CGMutablePath(), cf = canvas.frame
        for y in [cf.minY + 0.5, cf.maxY - 0.5] { fp.move(to: CGPoint(x: cf.minX, y: y)); fp.addLine(to: CGPoint(x: cf.maxX, y: y)) }
        frameLine.path = fp
        frameLine.mask = Self.sideFade(cf)
        frameLine.strokeColor = NSColor(white: 1, alpha: 0.85).cgColor; frameLine.fillColor = nil; frameLine.lineWidth = 1.5; frameLine.lineDashPattern = [5, 3]
        arena.addSublayer(frameLine)
        if editing || priEditing { frameLine.isHidden = true }
        if editing { placeEditedSprite() }
        let tag = CATextLayer(); barTag = tag
        tag.string = "drag the bubble"; tag.alignmentMode = .right; tag.fontSize = 9; tag.font = NSFont.systemFont(ofSize: 9, weight: .bold)
        tag.foregroundColor = NSColor(white: 1, alpha: 0.9).cgColor; tag.contentsScale = 2
        tag.frame = CGRect(x: canvas.frame.maxX - 206, y: canvas.frame.minY - 13, width: 200, height: 12)
        applyBar(animated: false)
        arena.addSublayer(readout)
        arena.addSublayer(flash)
    }

    func placeSprite() { fit() }

    /// A horizontal fade for a layer: opaque in the middle, nothing at the two ends.
    static func sideFade(_ r: CGRect) -> CALayer {
        let m = CAGradientLayer(); m.frame = r
        m.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        m.locations = [0, 0.16, 0.84, 1]; m.startPoint = CGPoint(x: 0, y: 0.5); m.endPoint = CGPoint(x: 1, y: 0.5)
        return m
    }

    func decode(_ file: String) -> Sprite? { loadSprite(path: file, scale: 2, height: 96) }

    /// The directions this animation has art for: the side view it always has, plus every angled file the pack carries for it (walk and idle
    /// have all eight, the other moods the 3/4 view). Plain sprites and extra animations only have their side view.
    /// The row that is the left-right mirror of a direction (down-right <-> down-left, ...): its art flipped gives this direction.
    static func mirrorRow(_ r: Int) -> Int { [0: 0, 1: 7, 2: 6, 3: 5, 4: 4, 5: 3, 6: 2, 7: 1][((r % 8) + 8) % 8] ?? r }
    /// Rows on the left half of the turntable walk west: the red arrow points that way.
    static func walksWest(_ r: Int) -> Bool { r == 5 || r == 6 || r == 7 }

    func availableRows(for k: String) -> Set<Int> {
        var rows: Set<Int> = [2, 6]   // a side view always comes with its mirror (a left view without its own art is the right view flipped)
        guard !variants.isEmpty, let path, !k.hasPrefix("x:") else { return rows }
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
        for r in 0..<8 where FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(k)-\(r).gif").path) { rows.insert(r); rows.insert(Self.mirrorRow(r)) }   // every direction also has its mirror
        return rows
    }

    /// The picture for an animation at the chosen angle: the pack's angled file when it has one (walk and idle have every angle, the
    /// other moods the 3/4 view), else the animation's own side-on picture. Never another animation standing in for it.
    func art(_ k: String, face: Int? = nil, wide: Bool = true) -> (sprite: Sprite, angled: Bool, mirrored: Bool)? {
        guard let s = artSource(k, face: face), var a = decode(s.file) else { return nil }
        // The sprite's working width (Smart Sync), in the studio's own units (the picture is 96 high here, the bar draws it `size` high): the picture is
        // centred on a canvas that wide before the frame edit, so a lunge or a moved picture is never cut at the side, as on the bar.
        if wide, let w = app.canvasWidth(for: path)?.width { a = a.widened(to: w * a.size.height / max(app.variantMetrics(path, k).size, 1)) }
        return (app.applyFrameEdit(a, path: path, key: s.editKey), s.angled, s.mirrored)
    }

    /// Which file is really shown for an animation turned to a direction, the key its frame edits are stored under (`AppDelegate.editKey`: the bare key
    /// for the side-view file, `<key>@<row>` for an angled one; a direction with no art of its own wears the mirror row's file, flipped), and whether
    /// it is shown mirrored. The frame editor and `art` both use it, so the editor edits exactly the pictures on screen.
    func artSource(_ k: String, face: Int? = nil) -> (file: String, editKey: String, angled: Bool, mirrored: Bool)? {
        guard let side = file(k) else { return nil }
        let facing = face ?? self.facing
        if facing != 2, !variants.isEmpty, let path, !k.hasPrefix("x:") {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            let f = dir.appendingPathComponent("angles/\(k)-\(facing).gif").path
            if FileManager.default.fileExists(atPath: f) { return (f, AppDelegate.editKey(k, file: f), true, false) }
            let m = Self.mirrorRow(facing)   // no art for this direction: the opposite direction's art, flipped
            let mf = dir.appendingPathComponent("angles/\(k)-\(m).gif").path
            if m != facing, FileManager.default.fileExists(atPath: mf) { return (mf, AppDelegate.editKey(k, file: mf), true, true) }
        }
        return (side, k, false, AppDelegate.plainMirror(k, facing))
    }

    /// Shows an animation (`message` is the dialogue line, nil = a plain description).
    /// A pick from the strip: the new animation comes in from the side it lies on.
    func pick(_ k: String) {
        let order = animationItems().map(\.key)
        let d = (order.firstIndex(of: k) ?? 0) - (order.firstIndex(of: key) ?? 0)
        show(k, message: nil, from: d == 0 ? 0 : (d > 0 ? 1 : -1))
    }

    /// The arrows: the previous / next animation of this Pokémon (wrapping round), sliding in with a sheen.
    func stepAnimation(_ d: Int) {
        let order = animationItems().map(\.key)
        guard !order.isEmpty else { return }
        let i = ((order.firstIndex(of: key) ?? 0) + d + order.count) % order.count
        show(order[i], message: nil, from: d)
    }

    func show(_ k: String, message: String?, flashIt: Bool = false, from dir: Int = 0) {
        guard has(k), path != nil else { return }
        if k != key { switchLook(to: k) }
        key = k
        selectAnim(k)
        spriteLayer.zPosition = k == "walk" ? 0 : 10   // like the bar: a lunge or swing is drawn over the chat bubble, never sliced by it
        let walkArt = art("walk")?.sprite
        var picture: Sprite
        var angled = false, flipArt = false
        var rotate = false
        if let a = art(k) { picture = a.sprite; angled = a.angled; flipArt = a.mirrored }
        else if let w = walkArt { picture = w; rotate = k == "sleep" }   // a plain sprite "sleeps" lying on its side
        else { return }
        facingLabel.stringValue = ["FRONT", "3/4 RIGHT", "SIDE RIGHT", "3/4 BACK RIGHT", "BACK", "3/4 BACK LEFT", "SIDE LEFT", "3/4 LEFT"][facing]
            + (angled || facing == 2 ? "" : " · SIDE ONLY")
        dialAvail = availableRows(for: k)
        CATransaction.begin(); CATransaction.setDisableActions(true); installDial(); CATransaction.commit()
        // Every animation is drawn with the creature the same size: scaled so its content is as tall as the walk picture's.
        let ref = walkArt ?? picture
        let naturalW = picture.size.width * picture.pixelScale   // the picture's own width in pixels; a wider canvas only gives it room (see `art`)
        wideFactor = max(CGFloat(picture.frames[0].width) / max(naturalW, 1), 1)
        fitInfo = (naturalW, CGFloat(picture.frames[0].height), CGFloat(max(ref.frames[0].height, 1)), CGFloat(max(ref.frames[0].height, 1)) / CGFloat(max(picture.frames[0].height, 1)))   // 1:1 with the bar: size is the whole picture's height, as the bar loads it
        refreshGhosts()
        txBegin(); CATransaction.setDisableActions(true)   // picture, transform and fit change at once: no cross-fade of the old picture, no eased flip
        fit()
        spriteLayer.contentsScale = 1
        spriteLayer.removeAllAnimations()
        paused = false
        spriteLayer.speed = Float(speeds[k] ?? 1)
        speedSteps.value = speeds[k] ?? 1
        spriteLayer.contents = picture.frames.first
        curPicture = picture
        if !moveMode, let a = frameAnimation(for: picture) { spriteLayer.add(a, forKey: "frames") }   // Move keeps every animation frozen on its first picture
        var t = CATransform3DIdentity
        if flipArt { t = CATransform3DScale(t, -1, 1, 1) }   // a direction without its own art: the opposite direction's art mirrored
        if rotate { t = CATransform3DRotate(t, .pi / 2, 0, 0, 1) }
        spriteLayer.transform = t
        txCommit()
        let name = k.hasPrefix("x:") ? String(k.dropFirst(2)) : (Self.moodNames[k] ?? k)
        showing = "\(k) angled=\(angled) facing=\(facing) frames=\(picture.frames.count) w=\(Int(spriteLayer.bounds.width)) h=\(Int(spriteLayer.bounds.height)) speed=\(speeds[k] ?? 1) file=\((file(k) as NSString?)?.lastPathComponent ?? "")"
        nameLabel.stringValue = buddyName
        if !editing, !priEditing, tab != 1 { nameLabel.tip = Credits.artTip(for: path) }   // right-click the name: who drew it
        say(message ?? (tab == 1 ? bubbleScopeText : "\(buddyName.uppercased()) uses \(name)!"))
        refreshBubbleChrome()   // the Bubble tab's readouts follow the animation now shown (applyLook ran before `key` changed)
        layout()
        if flashIt { burst() }   // a new Pokémon flashes in; moving between its animations has no transition at all
    }

    func rebuildExtras() { rebuildMenus() }

    /// A reaction test: plays the matching animation with its message (pain falls back to the hurt art when the Pokémon has no pain).
    func react(_ k: String, _ text: String) {
        let use = has(k) ? k : "sad"
        show(use, message: String(format: text, buddyName.uppercased()))
    }

    /// The new animation arrives: it slides in from the side it lies on, snapping to its place, while a bright sheen sweeps across the canvas.
    func transitionIn(from dir: Int) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let d = CGFloat(dir)
        let slide = CAKeyframeAnimation(keyPath: "position.x"); slide.isAdditive = true
        slide.values = [d * 70, d * -8, 0]; slide.keyTimes = [0, 0.7, 1]; slide.duration = 0.34
        slide.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.22
        let squash = CAKeyframeAnimation(keyPath: "transform.scale.y"); squash.isAdditive = false
        spriteLayer.add(slide, forKey: "slideIn"); spriteLayer.add(fade, forKey: "fadeIn")
        _ = squash
        let sheen = CAGradientLayer()
        sheen.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.55).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0.5); sheen.endPoint = CGPoint(x: 1, y: 0.5)
        let band = arena.bounds.width * 0.28
        sheen.frame = CGRect(x: 0, y: 0, width: band, height: arena.bounds.height)
        arena.addSublayer(sheen)
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = d > 0 ? arena.bounds.width + band : -band; sweep.toValue = d > 0 ? -band : arena.bounds.width + band
        sweep.duration = 0.42; sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { sheen.removeFromSuperlayer() }
        sheen.add(sweep, forKey: "sweep")
        sheen.position.x = d > 0 ? -band : arena.bounds.width + band
        CATransaction.commit()
    }

    /// The summoning: a white flash, the buddy grows out of the light and the dialogue announces it.
    func appear() { show("walk", message: "A wild \(buddyName.uppercased()) appeared!", flashIt: true) }

    func burst() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let f = CAKeyframeAnimation(keyPath: "opacity")
        f.values = [0, 1, 0.2, 0.8, 0]; f.keyTimes = [0, 0.2, 0.45, 0.6, 1]; f.duration = 0.6
        flash.add(f, forKey: "flash")
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.05, 1.25, 0.95, 1]; pop.keyTimes = [0, 0.5, 0.75, 1]; pop.duration = 0.55
        spriteLayer.add(pop, forKey: "pop")
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = arena.bounds.width * 0.5 + 60; slide.toValue = arena.bounds.width * 0.5; slide.duration = 0.45
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        spriteLayer.add(slide, forKey: "slide")
    }

    /// Types the dialogue line out letter by letter (a short-lived timer that exists only while the window is open and a line is typing).
    func say(_ text: String) {
        typer?.invalidate(); noteTimer?.cancel(); lastSaid = text; toastAction = nil; refreshStatusAction()
        dialogue.text = ""
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { dialogue.text = text; return }
        var i = 0
        let chars = Array(text)
        typer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            i += 1
            self.dialogue.text = String(chars.prefix(i))
            if i >= chars.count { t.invalidate(); self.typer = nil }
        }
    }

    /// A message for the status line (results of actions): shown at once, with an Undo link when it changed data; after a few seconds the line goes back to the
    /// dialogue (one-shot, no polling).
    func note(_ text: String, undo: (() -> Void)? = nil) {
        typer?.invalidate(); typer = nil; noteTimer?.cancel()
        dialogue.text = text
        toastAction = undo.map { u in ("Undo", { [weak self] in self?.toastAction = nil; u(); self?.refreshStatusAction() }) }
        refreshStatusAction()
        let w = DispatchWorkItem { [weak self] in guard let self else { return }; self.toastAction = nil; self.dialogue.text = self.lastSaid; self.refreshStatusAction() }
        noteTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo == nil ? 8 : 12), execute: w)
    }

    /// The footer's Group button shows its state: lit while animations are grouped, with their number as a badge.
    func refreshGroupChip() {
        groupChip.isOn = groupKeys.count > 1
        groupChip.badge = groupKeys.count > 1 ? groupKeys.count : 0
        groupChip.tip = groupKeys.count > 1 ? Tips.editing(groupKeys.count) : Tips.selectAll
    }

    func reload() { loadBarSettings(); reloadCaches(); if skyShown != app.skyPhase() { paintArena() }; fit(); CATransaction.flush() }
}
