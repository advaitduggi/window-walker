import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    var edCurrent: FrameEdit { FrameEdit(seq: edSeq, start: edStart, end: edEnd, adj: edAdj) }
    var edDirty: Bool { edCurrent != edOriginal || (speeds[key] ?? 1) != edSpeed0 }
    // MARK: Frame editor

    func enterEditor() {
        if moveMode { exitMove() }
        guard !editing, has(key), let src = artSource(key), let sp = decode(src.file), !sp.frames.isEmpty, let path else { return }
        edKey = src.editKey; edMirrored = src.mirrored   // exactly the art on screen, in the direction the studio is turned to
        edFrames = sp
        let identity = FrameEdit(seq: Array(0..<sp.frames.count), start: 0, end: sp.frames.count - 1, adj: Array(repeating: FrameEdit.plain, count: sp.frames.count))
        let e = app.frameEdit(path, edKey)
        let valid = e.map { $0.seq.allSatisfy { $0 < sp.frames.count } } ?? false
        edOriginal = valid ? e! : identity
        edSeq = edOriginal.seq; edStart = edOriginal.start; edEnd = edOriginal.end; edSel = min(edStart, edSeq.count - 1)
        edAdj = edSeq.indices.map { edOriginal.adjustment($0) }
        editing = true
        undoStack = []; redoStack = []; refreshUndo()
        // Everything of the usual settings leaves the viewer: only the picture and its timeline stay.
        edSpeed0 = speeds[key] ?? 1; speedSteps.value = edSpeed0
        let settings: [NSView] = [sizeBar, moveButton, groupChip, barToggle, tabChips[0], tabChips[1], tabChips[2], strip, symStrip, symPrev, symNext,
                                  scaleLabel, scaleSlider, scaleValue, bubbleReset, flipChip, animPrev, animNext, allChip, bubbleState, facingLabel, compass, syncButton, actionsButton, revertButton, onionToggle, speedSteps, offsetBar, stripPrev, stripNext]
        edHidden = settings.map { ($0, $0.isHidden) }
        settings.forEach { $0.isHidden = true }
        canvas.isHidden = true; frameLine.isHidden = true; barTag.isHidden = true; dialLayer.isHidden = true; guideLayer.isHidden = true
        spriteLayer.removeFromSuperlayer(); arena.insertSublayer(spriteLayer, below: flash)
        ghostLayers.values.forEach { $0.isHidden = true }
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, undoButton, redoButton, pictureReadout, playsReadout].forEach { $0.isHidden = false }
        makeHandles()
        window?.makeFirstResponder(self)
        stripPrev.onTap = { [weak self] in self?.stepFrame(-1) }   // the same arrows as the variation strip, now stepping through the frames
        stripNext.onTap = { [weak self] in self?.stepFrame(1) }
        prevBuddy.tip = Tips.backFrames; stripPrev.tip = Tips.prevFrame; stripNext.tip = Tips.nextFrame
        prevBuddy.onTap = { [weak self] in self?.leaveEditor() }   // the arrow at the top left goes back
        prevBuddy.setAccessibilityLabel("Back"); prevBuddy.isHidden = false; nextBuddy.isHidden = true
        nameLabel.tip = nil
        nameLabel.stringValue = (key.hasPrefix("x:") ? String(key.dropFirst(2)) : (Self.moodNames[key] ?? key)).uppercased()
        reloadTimeline(); showSelected(); refreshSave()
        frameStrip.layoutSubtreeIfNeeded()
        frameStrip.revealBrackets(selected: "\(edSel)")   // both brackets in view when they fit
        needsLayout = true
    }

    /// Back to the settings. With unsaved picture edits it asks first.
    func leaveEditor() {
        guard editing else { return }
        if edDirty {
            let a = NSAlert()
            a.messageText = "Save your changes to these frames?"
            a.informativeText = "This animation's pictures were edited and not saved yet."
            a.addButton(withTitle: "Save"); a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: performSaveFrames()
            case .alertSecondButtonReturn: speeds[key] = edSpeed0
            default: return
            }
        }
        closeEditor()
    }

    func closeEditor() {
        stopPlay()
        editing = false
        for (v, was) in edHidden { v.isHidden = was }
        edHidden = []
        canvas.isHidden = false; frameLine.isHidden = false; barTag.isHidden = false; dialLayer.isHidden = false; guideLayer.isHidden = false; rebuildGuides()
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, pictureReadout, playsReadout, scaleChip].forEach { $0.isHidden = true }
        edHandles.forEach { $0.removeFromSuperlayer() }; edHandles = []
        ghostLayers.values.forEach { $0.isHidden = false }
        refreshUndoState()
        stripPrev.onTap = { [weak self] in self?.stepAnimation(-1) }
        stripNext.onTap = { [weak self] in self?.stepAnimation(1) }
        prevBuddy.tip = Tips.prevBuddy; stripPrev.tip = Tips.prevAnimation; stripNext.tip = Tips.nextAnimation
        prevBuddy.onTap = { [weak self] in self?.step(-1) }
        prevBuddy.setAccessibilityLabel("Previous Pokémon"); prevBuddy.isHidden = true; nextBuddy.isHidden = true
        paintArena()           // puts the picture back into the bar canvas
        show(key, message: nil)
        setTab(tab)
        refreshSave()
        needsLayout = true
    }

    func performSaveFrames() {
        guard let path, let sp = edFrames else { return }
        let e = edCurrent
        let untouched = e.seq == Array(0..<sp.frames.count) && e.start == 0 && e.end == sp.frames.count - 1 && e.allPlain
        app.setFrameEdit(path: path, key: edKey, untouched ? nil : FrameEdit(seq: e.seq, start: e.start, end: e.end, adj: e.allPlain ? [] : e.adj))
        edOriginal = e
        let sv = speeds[key] ?? 1   // the speed set here is saved with the frames
        var all = app.defaults.dictionary(forKey: "animSpeeds") as? [String: [String: Double]] ?? [:]
        all[path, default: [:]][key] = sv == 1 ? nil : sv
        app.defaults.set(all, forKey: "animSpeeds")
        edSpeed0 = sv
        if path == app.spritePath { app.reloadSprite(); app.installPack(path) }   // the bar plays it at once
        app.integrateSmart(path, force: true)   // the walk's pictures changed: line the animations up again
    }

    func reloadTimeline() {
        guard let sp = edFrames else { return }
        frameStrip.tileReady = true
        let imgs = timelineImages()
        frameStrip.set(edSeq.enumerated().map { (title: "\($0.element + 1)", key: "\($0.offset)", image: imgs["\($0.offset)"] ?? sp.frames[$0.element]) }, current: "\(edSel)")
        dimTimeline()
    }

    /// Pictures outside the played stretch are faint, the brackets sit on its edges, and the readout says what plays.
    func dimTimeline() {
        frameStrip.setDimmed { k in (Int(k).map { $0 < self.edStart || $0 > self.edEnd } ?? false) }
        frameStrip.trim = (edStart, edEnd)
        refreshReadout()
    }

    /// Reset the selected picture's size and place (the pill, the chip, the tile menu and a double click all come here).
    func resetPicture() {
        guard editing, edAdj.indices.contains(edSel), edAdj[edSel] != FrameEdit.plain else { return }
        stopPlay(); pushUndo(); edAdj[edSel] = FrameEdit.plain; showSelected(); refreshSave()
    }

    /// "Start here" / "Stop here" from a tile's menu: the bracket jumps to that picture.
    func trimHere(_ i: Int, start: Bool) {
        guard editing, edSeq.indices.contains(i) else { return }
        let (s, e) = start ? (i, max(edEnd, i)) : (min(edStart, i), i)
        guard s != edStart || e != edEnd else { return }
        stopPlay(); pushUndo(); edStart = s; edEnd = e; dimTimeline(); refreshSave()
    }

    func showFrameMenu(_ k: String, _ tile: FilmTile, _ e: NSEvent) {
        guard editing, let i = Int(k), edSeq.indices.contains(i) else { return }
        stopPlay(); edSel = i; frameStrip.select(k); showSelected()
        menuHolders = []
        let m = NSMenu(); m.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
            let h = MenuAction(run); menuHolders.append(h)
            let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""); it.target = h; it.isEnabled = enabled; m.addItem(it)
        }
        add("Copy picture") { [weak self] in self?.duplicateFrame() }
        add("Delete picture", enabled: edSeq.count > 1) { [weak self] in self?.deleteFrame() }
        add("Reset picture", enabled: edAdj[i] != FrameEdit.plain) { [weak self] in self?.resetPicture() }
        m.addItem(.separator())
        add("Start here", enabled: i != edStart) { [weak self] in self?.trimHere(i, start: true) }
        add("Stop here", enabled: i != edEnd) { [weak self] in self?.trimHere(i, start: false) }
        m.addItem(.separator())
        add("Help") { [weak tile] in if let tile, let t = tile.tipText(at: NSPoint(x: tile.bounds.midX, y: tile.bounds.midY)) { Tip.show(t, from: tile) } }
        NSMenu.popUpContextMenu(m, with: e, for: tile)
    }

    /// Under the timeline: "Picture 3 of 10" on the left, "Plays 1 to 10" on the right, and the size chip when the picture is not plain.
    func refreshReadout() {
        guard editing, edSeq.indices.contains(edSel) else { return }
        let dirNames = ["front", "3/4 right", "side right", "3/4 back right", "back", "3/4 back left", "side left", "3/4 left"]
        pictureReadout.stringValue = "Picture \(edSel + 1) of \(edSeq.count) · Editing: \(dirNames[((facing % 8) + 8) % 8])"   // the direction is read-only here
        playsReadout.stringValue = edStart == edEnd ? "Plays \(edStart + 1)" : "Plays \(edStart + 1) to \(edEnd + 1)"
        let a = edAdj.indices.contains(edSel) ? edAdj[edSel] : FrameEdit.plain
        let moved = a[1] != 0 || a[2] != 0, sized = a[0] != 1
        scaleChip.isHidden = !(sized || moved)
        scaleChip.text = sized ? "\(Int((a[0] * 100).rounded()))%" + (moved ? " moved" : "") : "moved"
        placeReadouts()
    }
    func placeReadouts() {
        guard editing else { return }
        let y = topH + sceneH + 8 + rowH + 2, w = bounds.width
        let tw = ceil(pictureReadout.attributedStringValue.size().width) + 4
        pictureReadout.frame = NSRect(x: 4, y: y, width: tw, height: statusH)
        playsReadout.frame = NSRect(x: max(w - 4 - 200, tw + 8), y: y, width: min(200, max(w - tw - 16, 40)), height: statusH)
        scaleChip.frame = NSRect(x: 4 + tw + 8, y: y + 1, width: scaleChip.idealWidth, height: statusH - 2)
    }

    /// Four pixel squares on the picture's corners: dragging one scales the picture about its feet.
    func makeHandles() {
        edHandles.forEach { $0.removeFromSuperlayer() }
        edHandles = (0..<4).map { _ in
            let h = CALayer(); h.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
            h.backgroundColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
            h.borderColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1).cgColor; h.borderWidth = 2
            arena.insertSublayer(h, below: flash); return h
        }
    }
    func placeHandles() {
        guard editing, edHandles.count == 4 else { return }
        let r = spriteLayer.frame
        let pts = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, h) in edHandles.enumerated() { h.position = pts[i]; h.isHidden = playing }
        CATransaction.commit()
    }

    func stepFrame(_ d: Int) {
        guard editing, !edSeq.isEmpty else { return }
        stopPlay()
        edSel = min(max(edSel + d, 0), edSeq.count - 1)
        frameStrip.select("\(edSel)"); showSelected()
    }

    func snap() -> FrameSnap { FrameSnap(seq: edSeq, adj: edAdj, start: edStart, end: edEnd, sel: edSel) }
    func restore(_ f: FrameSnap) {
        edSeq = f.seq; edAdj = f.adj; edStart = f.start; edEnd = f.end; edSel = min(f.sel, f.seq.count - 1)
        reloadTimeline(); showSelected(); refreshSave(); refreshUndo()
    }
    func pushUndo() { undoStack.append(snap()); if undoStack.count > 100 { undoStack.removeFirst() }; redoStack = []; refreshUndo() }
    func undoEdit() { guard editing, let f = undoStack.popLast() else { return }; stopPlay(); redoStack.append(snap()); restore(f) }
    func redoEdit() { guard editing, let f = redoStack.popLast() else { return }; stopPlay(); undoStack.append(snap()); restore(f) }
    func refreshUndo() { undoButton.dim = undoStack.isEmpty; redoButton.dim = redoStack.isEmpty; undoButton.tip = undoStack.isEmpty ? Tips.nothingToUndo : Tips.undo; redoButton.tip = redoStack.isEmpty ? Tips.nothingToRedo : Tips.redo }
    /// Undo / redo of staged edits (Buddy and Bubble tabs) or of frame edits (the frame editor): one pair, one place.
    func refreshUndoState() {
        if editing { refreshUndo(); return }
        undoButton.dim = lookUndo.isEmpty; redoButton.dim = lookRedo.isEmpty
        undoButton.tip = lookUndo.isEmpty ? Tips.nothingToUndo : Tips.undo; redoButton.tip = lookRedo.isEmpty ? Tips.nothingToRedo : Tips.redo
    }

    func duplicateFrame() {
        guard editing, edSeq.indices.contains(edSel) else { return }
        stopPlay(); pushUndo()
        edSeq.insert(edSeq[edSel], at: edSel + 1); edAdj.insert(edAdj[edSel], at: edSel + 1)
        if edSel < edStart { edStart += 1; edEnd += 1 } else if edSel <= edEnd { edEnd += 1 }
        edSel += 1
        reloadTimeline(); showSelected(); refreshSave()
    }

    func deleteFrame() {
        guard editing, edSeq.count > 1, edSeq.indices.contains(edSel) else { return }
        stopPlay(); pushUndo()
        edSeq.remove(at: edSel); edAdj.remove(at: edSel)
        if edSel < edStart { edStart -= 1; edEnd -= 1 } else if edSel <= edEnd { edEnd = max(edEnd - 1, edStart) }
        edStart = min(max(edStart, 0), edSeq.count - 1); edEnd = min(max(edEnd, edStart), edSeq.count - 1)
        edSel = min(edSel, edSeq.count - 1)
        reloadTimeline(); showSelected(); refreshSave()
    }

    /// The stage shows only the picture chosen in the timeline, with its own size and position (draggable); nothing plays until PLAY.
    func showSelected() {
        guard editing, let sp = edFrames, edSeq.indices.contains(edSel) else { return }
        scheduleTiles()   // an edit shows in its tile (one refresh after a burst)
        let a = edAdj[edSel]
        let f = sp.frames[edSeq[edSel]]
        let h: CGFloat = min(170, floorY - 50), base = h / CGFloat(f.height)
        let w = CGFloat(f.width) * base
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.removeAllAnimations()
        spriteLayer.speed = Float(speeds[key] ?? 1); spriteLayer.contentsScale = 1; spriteLayer.magnificationFilter = .nearest
        spriteLayer.contents = f
        let s = CGFloat(a[0])
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: w * s, height: h * s)
        spriteLayer.position = CGPoint(x: arena.bounds.width / 2 + CGFloat(a[1]) * w * (edMirrored ? -1 : 1), y: floorY + 24 - h * s / 2 - CGFloat(a[2]) * h)
        spriteLayer.transform = edMirrored ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity   // the mirror row's art is shown flipped, as the studio does
        CATransaction.commit()
        playButton.symbol = "play.fill"
        placeHandles(); refreshReadout(); delButton.dim = edSeq.count <= 1
    }

    func placeEditedSprite() { if !playing { showSelected() } }

    /// Plays the animation from the start bracket to the stop bracket (pictures with their own sizes and positions) until stopped.
    func startPlay() {
        guard editing, let sp = edFrames, edCurrent.range != nil else { return }
        let shown = edCurrent.apply(to: sp)
        guard let f = shown.frames.first else { return }
        playing = true
        playButton.symbol = "pause.fill"
        edHandles.forEach { $0.isHidden = true }; scaleChip.isHidden = true
        let h: CGFloat = min(170, floorY - 50), base = h / CGFloat(f.height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.removeAllAnimations()
        spriteLayer.speed = Float(speeds[key] ?? 1)   // exactly the speed the main viewer plays this variation at
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: CGFloat(f.width) * base, height: h)
        spriteLayer.position = CGPoint(x: arena.bounds.width / 2, y: floorY + 24 - h / 2)
        spriteLayer.contents = f
        CATransaction.commit()
        if let a = frameAnimation(for: shown) { spriteLayer.add(a, forKey: "frames") }
        playMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in   // a click anywhere else stops it
            guard let self else { return e }
            if !self.playButton.bounds.contains(self.playButton.convert(e.locationInWindow, from: nil)) { self.stopPlay() }
            return e
        }
    }

    func stopPlay() {
        if let m = playMonitor { NSEvent.removeMonitor(m); playMonitor = nil }
        guard playing else { return }
        playing = false
        showSelected()
    }

    /// Something was changed in the studio and not saved yet (in the frame editor: the picture edits of that animation).
    var hasUnsaved: Bool {
        if priEditing { return priOrder != priOriginal }
        if editing { return edDirty }
        let speedsDraft = speeds.filter { $0.value != 1 }
        return anyEdit || !dirtyLooks.isEmpty || eventDraft != app.eventChoices(for: path) || speedsDraft != app.animationSpeeds(for: path).filter { $0.value != 1 }
    }
}
