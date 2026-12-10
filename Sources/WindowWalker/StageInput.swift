import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    // Direct manipulation. Buddy tab: drag the buddy to move it (height and sideways place), drag a corner square to scale it from the feet (Alt: from the centre).
    // Bubble tab: drag the bubble, drag its corners to scale it. While dragging, the animation freezes on its first picture (the Walk ghost stays behind) and
    // resumes on release.
    func arenaPoint(_ e: NSEvent) -> CGPoint { let p = convert(e.locationInWindow, from: nil); return CGPoint(x: p.x, y: p.y - topH) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var buddyBox: CGRect { spriteLayer.convert(spriteLayer.bounds, to: arena) }
    var bubbleBox: CGRect { bubbleLayer.convert(bubbleLayer.bounds, to: arena) }
    func readoutText() -> (String, Bool) {
        guard let g = guideInfo else { return ("\(Int(sizePt.rounded())) pt", false) }
        return ("\(Int(sizePt.rounded())) pt, gap \(String(format: "%.1f", g.gap)), \(Int((g.overlap * 100).rounded()))% below, height \(String(format: "%+.1f", g.height))", g.gapWarn || g.sinkWarn || g.gap < 0)
    }
    func showReadout() {
        let (t, warn) = readoutText()
        let box = buddyBox
        CATransaction.begin(); CATransaction.setDisableActions(true)
        readout.string = NSAttributedString(string: t, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .heavy), .foregroundColor: warn ? NSColor.systemOrange : NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)])
        let w = CGFloat(t.count) * 6.4 + 12
        readout.bounds = CGRect(x: 0, y: 0, width: w, height: 16)
        readout.position = CGPoint(x: min(max(box.midX, w / 2 + 4), arena.bounds.width - w / 2 - 4), y: max(box.minY - 12, 12))
        readout.isHidden = false
        CATransaction.commit()
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = arenaPoint(event)
        if editing {   // the picture shown is dragged to where it should stand
            stopPlay()
            guard edAdj.indices.contains(edSel) else { return }
            dragPushed = false
            if edHandles.contains(where: { !$0.isHidden && $0.frame.insetBy(dx: -6, dy: -6).contains(p) }) {   // a corner: scale about the feet
                let anchor = CGPoint(x: spriteLayer.position.x, y: spriteLayer.position.y + spriteLayer.bounds.height / 2)
                scaleDrag = (anchor, max(hypot(p.x - anchor.x, p.y - anchor.y), 8), edAdj[edSel][0]); return
            }
            if spriteLayer.frame.insetBy(dx: -6, dy: -6).contains(p) {
                if event.clickCount == 2 { resetPicture(); return }   // double click: back to plain
                frameDrag = (p, edAdj[edSel][1], edAdj[edSel][2]); NSCursor.closedHand.set()
            }
            return
        }
        guard !priEditing, tab < 2 else { return }
        if tab == 1 {   // the bubble: its corners scale it, the rest moves it; a click on the buddy goes back to the Buddy tab
            let b = bubbleBox
            if b.insetBy(dx: -8, dy: -8).contains(p) { pushLookUndo("bubble"); dragging = true; dragStart = (p, bubbleDX, bubbleDY); NSCursor.closedHand.set(); return }
            if buddyBox.insetBy(dx: -6, dy: -6).contains(p) { setTab(0) }
            return
        }
        dialFocused = handleHit(p)
        if dialFocused { pushLookUndo("dial"); dialDragging = true; NSCursor.closedHand.set(); applyDialHover(); dialTicks.values.forEach { $0.opacity = 1 }; showDialChip(); dialMove(to: p); return }
        if dialHit(p) { nudgeHandle(); return }   // a tick or the bare ring: nothing turns
        let box = buddyBox
        if bubbleLayer.opacity > 0, bubbleBox.insetBy(dx: -6, dy: -6).contains(p), !box.contains(p) { setTab(1); return }   // the faint bubble on the stage opens the Bubble tab
        if box.insetBy(dx: -6, dy: -6).contains(p) {
            if event.clickCount == 2 { resetToAuto(selectedKeys); return }
            pushLookUndo("drag"); beginFreeze()
            moveDrag = (p, offsetPt, shiftFrac); NSCursor.closedHand.set(); showReadout()
        }
    }
    override func mouseDragged(with event: NSEvent) {
        if editing, let sd = scaleDrag, edAdj.indices.contains(edSel) {
            let p = arenaPoint(event)
            let s = min(max((sd.s0 * Double(hypot(p.x - sd.anchor.x, p.y - sd.anchor.y) / sd.d0) * 100).rounded() / 100, 0.2), 3)
            if s != edAdj[edSel][0] {
                if !dragPushed { pushUndo(); dragPushed = true }   // one undo step per drag
                edAdj[edSel][0] = s; showSelected(); refreshSave()
            }
            return
        }
        if editing, let d = frameDrag, edAdj.indices.contains(edSel), let sp = edFrames {
            let f = sp.frames[edSeq[edSel]], h: CGFloat = min(170, floorY - 50), w = CGFloat(f.width) * h / CGFloat(f.height)
            let p = arenaPoint(event)
            let nx = min(max(d.dx + Double((p.x - d.p.x) / w) * (edMirrored ? -1 : 1), -1), 1), ny = min(max(d.dy - Double((p.y - d.p.y) / h), -1), 1)
            if nx != edAdj[edSel][1] || ny != edAdj[edSel][2] {
                if !dragPushed { pushUndo(); dragPushed = true }   // one undo step per drag
                edAdj[edSel][1] = nx; edAdj[edSel][2] = ny; showSelected(); refreshSave()
            }
            return
        }
        if moveMode, let d = moveDrag {
            let p = arenaPoint(event), k = Self.bubbleK
            let r = key == "walk" ? offsetRange : variantOffsetRange, lo = CGFloat(r.lowerBound), hi = CGFloat(r.upperBound)
            offsetPt = min(max(((d.off - (p.y - d.p.y) / k) * 10).rounded() / 10, lo), hi)
            shiftFrac = event.modifierFlags.contains(.shift) ? d.shift : min(max(d.shift + Double((p.x - d.p.x) / max(spriteLayer.bounds.width / wideFactor, 1)), -0.6), 0.6)   // Shift locks to the vertical axis
            offsetChanged = true; shiftChanged = true
            offsetBar.value = Double(offsetPt)
            CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
            showReadout(); refreshSave(); return
        }
        if dialDragging { dialMove(to: arenaPoint(event)); return }
        guard dragging, let st = dragStart else { return }
        let p = arenaPoint(event), k = Self.bubbleK
        bubbleDX = min(max((st.dx + (p.x - st.p.x) / k).rounded(), CGFloat(bubbleXRange.lowerBound)), CGFloat(bubbleXRange.upperBound))
        bubbleDY = min(max((st.dy - (p.y - st.p.y) / k).rounded(), -60), 60)
        bubbleChanged = true
        groupSync()
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        refreshSave()
        let atEdge = bubbleDX <= CGFloat(bubbleXRange.lowerBound) || bubbleDX >= CGFloat(bubbleXRange.upperBound) || abs(bubbleDY) >= 60
        note(atEdge ? "Bubble is at the edge of the window" : "x \(Int(bubbleDX)), y \(Int(bubbleDY)), " + String(format: "%.1fx", Double(bubbleScale)))
    }
    /// Pinch (trackpad) or scroll over the buddy to resize it from the feet; over the bubble in the Bubble tab it resizes the bubble.
    override func magnify(with event: NSEvent) { scaleBy(1 + event.magnification) }
    override func scrollWheel(with event: NSEvent) {
        guard !editing, !priEditing, tab < 2 else { super.scrollWheel(with: event); return }
        let p = arenaPoint(event)
        guard (tab == 1 ? bubbleBox : buddyBox).insetBy(dx: -10, dy: -10).contains(p) else { super.scrollWheel(with: event); return }
        scaleBy(1 + event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.004 : 0.03))
    }
    func scaleBy(_ factor: CGFloat) {
        guard factor.isFinite, factor > 0, !editing, !priEditing else { return }
        if tab == 1 {
            applyScale(min(max(bubbleScale * factor, CGFloat(bubbleScaleRange.lowerBound)), CGFloat(bubbleScaleRange.upperBound)))
            return
        }
        guard tab == 0 else { return }
        pushLookUndo("pinch")
        sizePt = min(max((sizePt * factor * 10).rounded() / 10, CGFloat(sizeRange.lowerBound)), CGFloat(sizeRange.upperBound))   // the feet stay where they are
        sizeChanged = true; sizeBar.value = Double(sizePt)
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        showReadout(); refreshSave()
        readoutHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.readout.isHidden = true }
        readoutHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
    }
    override func mouseUp(with event: NSEvent) {
        let wasPlacing = moveDrag != nil, wasDial = dialDragging
        moveDrag = nil; frameDrag = nil; scaleDrag = nil; dragging = false; dialDragging = false; NSCursor.arrow.set()
        if wasDial {   // the first completed drag: the pulse stops and the FORWARD / BACK captions go
            hideDialChip()
            if !dialLearned { UserDefaults.standard.set(1, forKey: "dialLearned"); dialCaptions.forEach { $0.removeFromSuperlayer() }; dialCaptions = [] }
            applyDialHover()
            window?.invalidateCursorRects(for: self)
        }
        if wasPlacing { endFreeze(); readout.isHidden = true }
        refreshSave()
        if event.clickCount == 1, wasPlacing, tab == 0, groupKeys.count > 1 { say("Editing \(groupKeys.count) animations: the change went to all of them.") }
    }
    /// While dragging, the animation stands still on its first picture (what the old MOVE button did) with the Walk ghost behind it.
    func beginFreeze() {
        guard !moveMode else { return }
        enterMove(silent: true)
    }
    func endFreeze() { exitMove() }

    // Keyboard: arrows nudge 1 pt (Shift 5), + / - scale 1 pt, Space plays or pauses, [ ] step the animations, Esc leaves things.
    override func keyDown(with event: NSEvent) {
        if editing {   // the frame editor: arrows pick the picture, Delete removes it, Space plays
            switch event.keyCode {
            case 49: playing ? stopPlay() : startPlay()
            case 123: stepFrame(-1)
            case 124: stepFrame(1)
            case 51, 117: deleteFrame()
            default: super.keyDown(with: event)
            }
            return
        }
        guard !priEditing else { super.keyDown(with: event); return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 5 : 1
        switch event.keyCode {
        case 123 where dialFocused && tab == 0: stepDial(-1)
        case 124 where dialFocused && tab == 0: stepDial(1)
        case 123: nudge(dx: -step, dy: 0)
        case 124: nudge(dx: step, dy: 0)
        case 125: nudge(dx: 0, dy: -step)
        case 126: nudge(dx: 0, dy: step)
        case 49: togglePause()
        case 44 where event.modifierFlags.contains(.shift): replayTour()   // ?
        default:
            switch event.charactersIgnoringModifiers ?? "" {
            case "[": stepAnimation(-1)
            case "]": stepAnimation(1)
            case "+", "=": nudgeSize(step)
            case "-", "_": nudgeSize(-step)
            default: super.keyDown(with: event)
            }
        }
    }
    override func cancelOperation(_ sender: Any?) {
        if tourStep >= 0 { endTour(); return }
        if app.resyncRunning { resyncCommand(); return }
        if !unsavedBar.isHidden { dismissUnsavedBar(); return }
        if editing { leaveEditor(); return }   // Esc is the same as the Back arrow (it asks first when there are unsaved picture edits)
        if moveMode { exitMove(); readout.isHidden = true; return }
        if groupKeys.count > 1 { clearSelection(); return }
        super.cancelOperation(sender)   // nothing left to cancel: on to the window, which closes
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command), !(window?.firstResponder is NSText) else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch (event.charactersIgnoringModifiers ?? "").lowercased() {
        case "s": save(); return true
        case "z": if editing { shift ? redoEdit() : undoEdit() } else { shift ? redoLooks() : undoLooks() }; return true
        case "a": if !editing, !priEditing, tab == 0 { selectAll(); return true }; return false
        case "d": if editing { duplicateFrame(); return true }; return false
        default: return false
        }
    }
    func nudge(dx: CGFloat, dy: CGFloat) {
        guard tab == 0, !editing else { return }
        pushLookUndo("nudge")
        let r = key == "walk" ? offsetRange : variantOffsetRange
        offsetPt = min(max(offsetPt + dy, CGFloat(r.lowerBound)), CGFloat(r.upperBound))
        shiftFrac = min(max(shiftFrac + Double(dx / max(spriteLayer.bounds.width / wideFactor / Self.bubbleK, 1)), -0.6), 0.6)
        offsetChanged = offsetChanged || dy != 0; shiftChanged = shiftChanged || dx != 0
        offsetBar.value = Double(offsetPt)
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        refreshSave()
    }
    func nudgeSize(_ d: CGFloat) {
        guard tab == 0, !editing else { return }
        pushLookUndo("nudgesize")
        sizePt = min(max(sizePt + d, CGFloat(sizeRange.lowerBound)), CGFloat(sizeRange.upperBound)); sizeChanged = true; sizeBar.value = Double(sizePt)
        CATransaction.begin(); CATransaction.setDisableActions(true); fit(); CATransaction.commit()
        refreshSave()
    }
    func togglePause() {
        paused.toggle()
        spriteLayer.speed = paused ? 0 : Float(speeds[key] ?? 1)
        say(paused ? "Paused. Space plays again." : "Playing.")
    }

    override func resetCursorRects() {
        if tab == 1 { let r = bubbleLayer.convert(bubbleLayer.bounds, to: arena); addCursorRect(NSRect(x: r.minX, y: r.minY + topH, width: r.width, height: r.height), cursor: .openHand) }
        else if tab == 0, !editing, !priEditing, !dialLayer.isHidden { let p = dialKnob.position; addCursorRect(NSRect(x: p.x - 19, y: p.y - 15 + topH, width: 38, height: 30), cursor: .openHand) }   // the ring itself stays an arrow
    }

    /// Height in pixels of the opaque part of a picture, over up to eight of its frames.
    static func contentHeight(of sprite: Sprite) -> Int {
        var lo = Int.max, hi = -1
        let step = max(sprite.frames.count / 8, 1)
        for f in stride(from: 0, to: sprite.frames.count, by: step) {
            let img = sprite.frames[f]
            let w = img.width, h = img.height
            var px = [UInt8](repeating: 0, count: w * h)
            guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { continue }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            for y in 0..<h where px[(y * w)..<((y + 1) * w)].contains(where: { $0 > 8 }) { lo = min(lo, y); hi = max(hi, y) }
        }
        return hi >= lo ? hi - lo + 1 : 0
    }
}
