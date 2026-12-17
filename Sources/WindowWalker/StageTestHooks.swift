import AppKit

#if SELFTEST
/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    var stateForTest: String { "\(showing) drawnH=\(Int(spriteLayer.bounds.height)) k=\(Self.bubbleK) look=\(Int(sizePt)),\(Int(offsetPt)),\(Int(bubbleDX)),\(Int(bubbleDY)),\(bubbleScale),\(facing) moveMode=\(moveMode) frozen=\(spriteLayer.animation(forKey: "frames") == nil) ghosts=\(ghostLayers.count) ghostOpacity=\(ghostLayers.values.first?.opacity ?? -1)" }
    var dialogueForTest: String { dialogue.text }
    func testReaction(_ i: Int) { if Self.reactions.indices.contains(i) { react(Self.reactions[i].key, Self.reactions[i].text) } }
    func testFace(_ f: Int) { facing = f; facingChanged = true; show(key, message: nil) }
    func testShow(_ k: String) { show(k, message: nil) }
    func testGroup(_ keys: String) { groupKeys = Set(keys.split(separator: ",").map(String.init).filter { has($0) }); syncBase = draftLook; syncSpeed = speeds[key] ?? 1; strip.setGroup(groupKeys) }
    func testSize(_ v: Double) { sizeBar.onChange?(v) }
    func testSync() { syncSmart(wait: true) }
    /// The Events pane's battle page: its rows, and a PNG of it. `pick` = the option to put on move 1.
    func testBattlePage(_ path: String, _ pick: String) -> String {
        setTab(2); eventsPanel.battlePage = true
        if !pick.isEmpty { eventDraft["move1"] = pick; rebuildEvents(); refreshSave() }
        layoutSubtreeIfNeeded()
        if let rep = eventsPanel.bitmapImageRepForCachingDisplay(in: eventsPanel.bounds) {
            eventsPanel.cacheDisplay(in: eventsPanel.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        return "rows=\(eventsPanel.rows.filter { $0.id.hasPrefix("move") }.map { "\($0.id):\($0.title):\($0.options.count)" }.joined(separator: ","))"
    }
    func testSaveEvents() { performSave() }
    func testEvent(_ id: String, _ key: String) { setTab(2); eventDraft[id] = key.isEmpty ? nil : key; rebuildEvents(); refreshSave() }
    var eventsInfo: String { "tab=\(tab) rows=\(eventsPanel.rows.count) shown=\(!eventsPanel.isHidden) draft=\(eventDraft.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")) saveDim=\(saveButton.dim)" }
    var savedDimForTest: Bool { saveButton.dim }
    func testLooks() -> String { looks.keys.sorted().map { "\($0)=\(Int(looks[$0]!.size)),\(Int(looks[$0]!.offset))" }.joined(separator: " ") + " dirty=" + dirtyLooks.sorted().joined(separator: ",") + " group=" + groupKeys.sorted().joined(separator: ",") }
    func testSpeed(_ v: Double) { speeds[key] = v; spriteLayer.speed = Float(v); speedSteps.value = v }
    func testSave() { performSave() }   // synchronous, without the progress animation
    func testWheel(_ which: String) {}
    func testCloseWheel() {}
    /// `settings act <command...>`: drives the studio's interactions with real events and the real code paths; prints the state afterwards.
    func testInteract(_ a: [String]) -> String {
        func event(_ type: NSEvent.EventType, _ arena: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
            guard let w = window else { return nil }
            let pt = convert(NSPoint(x: arena.x, y: arena.y + topH), to: nil)
            return NSEvent.mouseEvent(with: type, location: pt, modifierFlags: flags, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
        }
        func num(_ i: Int) -> CGFloat { a.count > i ? CGFloat(Double(a[i]) ?? 0) : 0 }
        switch a.first ?? "state" {
        case "drag":   // drag the buddy by (dx, dy) stage points
            let b = buddyBox, c = CGPoint(x: b.midX, y: b.midY)
            if let d = event(.leftMouseDown, c), let m = event(.leftMouseDragged, CGPoint(x: c.x + num(1), y: c.y + num(2))), let u = event(.leftMouseUp, CGPoint(x: c.x + num(1), y: c.y + num(2))) { mouseDown(with: d); mouseDragged(with: m); mouseUp(with: u) }
        case "pinch": scaleBy(num(1))   // a factor, like a pinch
        case "select": selectAnimation(a.count > 1 ? a[1] : key, a.count > 2 ? (a[2] == "cmd" ? .command : (a[2] == "shift" ? .shift : [])) : [])
        case "selectall": selectAll()
        case "nudge": nudge(dx: num(1), dy: num(2))
        case "auto":
            guard let path else { break }
            var cur: [String: [Double]] = [:]
            for (k, l) in looks { cur[k] = [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx] }
            let keys = a.count > 1 ? Set(a[1].split(separator: ",").map(String.init)) : selectedKeys
            pushLookUndo("auto")
            applyAuto(app.smartLooks(path, from: cur, refitWalk: keys.contains("walk")), keys, path)
        case "actions":   // actions list | actions run <id> [shift] | actions include on|off | actions open | actions close
            let sub = a.count > 1 ? a[1] : "list"
            if sub == "run", a.count > 2 { actionItems().compactMap { $0 }.first { $0.id == a[2] }?.run(a.count > 3 && a[3] == "shift") }
            if sub == "open" { showActions() }
            if sub == "close" { actionsPop?.close() }
            let its = actionItems()
            let v = actionsPop?.contentViewController?.view as? ActionsMenuView
            let alpha = v?.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.alphaComponent } ?? -1
            var inside = "n/a"
            if let v, let w = window, let pw = v.window { inside = "\(w.frame.insetBy(dx: -300, dy: -300).contains(pw.frame))" }
            return "ACTIONS tab=\(tab) items=[\(its.map { $0?.title ?? "-" }.joined(separator: "|"))] ids=[\(its.compactMap { $0?.id }.joined(separator: ","))] longest=\(its.compactMap { $0?.title.count }.max() ?? 0) maxTip=\(its.compactMap { $0?.tip.count }.max() ?? 0) popAlpha=\(alpha) popInside=\(inside) height=\(Int(v?.frame.height ?? 0)) tabs=\(tab)"
        case "help":   // help <window x> <window y>: the same handler a right-click calls
            let ok = showHelp(for: NSPoint(x: num(1), y: num(2)))
            return "HELP shown=\(Tip.isShown) ok=\(ok) text=\(Tip.lastText)"
        case "revert": revertTapped()
        case "undo": undoLooks()
        case "redo": redoLooks()
        case "save": performSave()
        case "askclose": _ = requestClose()
        case "bar": if !unsavedBar.isHidden { finishUnsaved { $0.revert() } }
        case "resync": resyncCommand()
        case "tour": startTour()
        case "tourend": endTour()
        default: break
        }
        let cs = strip.keys.filter { isCustom($0) }.sorted().joined(separator: ",")
        let l = looks[key]
        return "INTERACT key=\(key) size=\(String(format: "%.1f", Double(sizePt))) offset=\(String(format: "%.1f", Double(offsetPt))) shift=\(String(format: "%.3f", shiftFrac)) custom=[\(cs)] dirty=[\(dirtyLooks.sorted().joined(separator: ","))] group=[\(groupKeys.sorted().joined(separator: ","))] auto=[\(autoStaged.sorted().joined(separator: ","))] unsaved=\(hasUnsaved) bar=\(!unsavedBar.isHidden) tour=\(tourStep) undo=\(lookUndo.count) status=\(dialogue.text) action=\(dialogue.action ?? "-") stored=\(l.map { "\($0.size),\($0.offset)" } ?? "-") readout=\(readout.isHidden ? "off" : "on") moveMode=\(moveMode)"
    }

    func testFrames(_ c: String) {
        switch c {
        case "open": enterEditor()
        case "dup": duplicateFrame()
        case "del": deleteFrame()
        case "next": edSel = min(edSel + 1, edSeq.count - 1); frameStrip.select("\(edSel)")
        case "range": edStart = 1; edEnd = max(edSeq.count - 2, 1); dimTimeline(); refreshSave()
        case "tab1": setTab(1)
        case "move": enterMove()
        case "ghost:idle": toggleGhost("idle")
        case "ghost:walk": toggleGhost("walk")
        case "moveoff": exitMove()
        case "movenudge": offsetPt -= 14; shiftFrac += 0.9; offsetChanged = true; shiftChanged = true; fit(); refreshSave()
        case "priority": enterPriority()
        case "priswap": priOrder.swapAt(0, 3); priStack.order = priOrder.map { $0.rawValue }; refreshSave()
        case "priback": leavePriority()
        case "undo": undoEdit()
        case "redo": redoEdit()
        case "reorder": frameStrip.onReorder?(0, max(edSeq.count - 1, 0))
        case "play": startPlay()
        case "stop": stopPlay()
        case "scale": edAdj[edSel][0] = 1.5; showSelected(); refreshSave()
        case "framemove": edAdj[edSel][1] = 0.1; edAdj[edSel][2] = 0.05; showSelected(); refreshSave()
        case "save": performSaveFrames()
        case "close": closeEditor()
        default: break
        }
        framesReport = ("FRAMES pri=\(priEditing) \(priOrder.map { $0.rawValue }.joined(separator: ">")) editing=\(editing) seq=\(edSeq.count) start=\(edStart) end=\(edEnd) dirty=\(edDirty)")
    }
    /// `settings layout <0|1|2|frames|priority>`: every visible control's frame, whether two intersect or one leaves the studio, and where the right group's buttons sit.
    func layoutReport(_ what: String) -> String {
        if priEditing { closePriority() }
        if editing { closeEditor() }
        switch what {
        case "1": setTab(1)
        case "2": setTab(2)
        case "frames": setTab(0); enterEditor()
        case "priority": setTab(1); enterPriority()
        default: setTab(0)
        }
        needsLayout = true; layoutSubtreeIfNeeded()
        let skip: [NSView] = [eventsPanel, compass, facingLabel]
        let vs = subviews.filter { !$0.isHidden && !skip.contains($0) && $0.frame.width > 0 && !($0 is DialogueView && false) }
        var overlaps: [String] = [], outside: [String] = []
        func nm(_ v: NSView) -> String { v.accessibilityLabel() ?? (v.isMember(of: NSView.self) ? "NSView@\(Int(v.frame.minX)),\(Int(v.frame.minY)),\(Int(v.frame.width))x\(Int(v.frame.height))" : String(describing: type(of: v))) }
        for (i, a) in vs.enumerated() {
            if a.frame.minX < -0.5 || a.frame.minY < -0.5 || a.frame.maxX > bounds.width + 0.5 || a.frame.maxY > bounds.height + 0.5 { outside.append(nm(a)) }
            for b in vs[(i + 1)...] where a.frame.insetBy(dx: 0.5, dy: 0.5).intersects(b.frame.insetBy(dx: 0.5, dy: 0.5)) {
                if (a === eventsPanel || b === eventsPanel) { continue }
                overlaps.append("\(nm(a))|\(nm(b))")
            }
        }
        if tab == 2, !eventsPanel.isHidden { for v in vs where v.frame.intersects(eventsPanel.frame) && !(v === dialogue) { overlaps.append("events|\(nm(v))") } }
        func x(_ v: NSView) -> String { v.isHidden ? "-" : "\(Int(v.frame.minX))" }
        return "LAYOUT what=\(what) w=\(Int(bounds.width)) h=\(Int(bounds.height)) sceneH=\(Int(sceneH)) overlaps=[\(overlaps.joined(separator: ","))] outside=[\(outside.joined(separator: ","))] groupX=\(x(groupChip)) flipX=\(x(flipChip)) actionsX=\(x(actionsButton)) resetX=\(x(bubbleReset)) revertX=\(x(revertButton)) undoX=\(x(undoButton)) syncX=\(x(syncButton)) allX=\(x(allChip)) priX=\(x(priorityButton)) priY=\(priorityButton.isHidden ? "-" : "\(Int(priorityButton.frame.minY))") stateX=\(x(bubbleState)) labelX=\(x(scaleLabel)) sliderX=\(x(scaleSlider)) sliderW=\(scaleSlider.isHidden ? "-" : "\(Int(scaleSlider.frame.width))") valueX=\(x(scaleValue)) animPrevX=\(x(animPrev)) animNextX=\(x(animNext)) plateX=\(x(nameLabel)) plateW=\(Int(nameLabel.frame.width)) plate=\(nameLabel.stringValue.replacingOccurrences(of: " ", with: "_")) symStripX=\(x(symStrip)) symStripW=\(symStrip.isHidden ? "-" : "\(Int(symStrip.frame.width))") status=\(dialogue.isHidden ? "hidden" : "shown")"
    }

    func testNumClick() -> String {
        guard let w = window else { return "nowindow" }
        let pt = sizeBar.convert(NSPoint(x: sizeBar.bounds.midX, y: 10), to: nil)
        let hit = w.contentView?.superview?.hitTest(pt)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: pt, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: pt, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
        let yy = sizeBar.convert(down.locationInWindow, from: nil).y
        sizeBar.mouseDown(with: down)
        let direct = "y=\(yy) sub=\(sizeBar.subviews.count)"
        w.sendEvent(down)
        let afterDown = "sub=\(sizeBar.subviews.count) fr=\(String(describing: w.firstResponder).prefix(40))"
        w.sendEvent(up)
        return "direct[\(direct)] afterDown[\(afterDown)] hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil") sub=\(sizeBar.subviews.count) fr=\(String(describing: w.firstResponder).prefix(60)) key=\(w.isKeyWindow) sizeBar=\(sizeBar.frame) hidden=\(sizeBar.isHidden)"
    }
    func testBubble(_ x: CGFloat, _ y: CGFloat) { bubbleDX = x; bubbleDY = y; bubbleChanged = true; placeBubble() }
    func testStep(_ d: Int) { step(d) }
    func testSnapshot(_ path: String) {
        layoutSubtreeIfNeeded()
        let w = Int(bounds.width * 2), h = Int(bounds.height * 2)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: 2, y: 2); ctx.translateBy(x: 0, y: bounds.height); ctx.scaleBy(x: 1, y: -1)
        layer?.render(in: ctx)
        if let img = ctx.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d) }
    }
}
#endif
