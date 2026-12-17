import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    var anyEdit: Bool { sizeChanged || offsetChanged || shiftChanged || bubbleChanged || scaleChanged || facingChanged }
    var draftLook: Look { Look(size: Double(sizePt), offset: Double(offsetPt), bx: Double(bubbleDX), by: Double(bubbleDY), bs: Double(bubbleScale), face: facing, flip: bubbleFlip, dx: shiftFrac) }
    /// What a variation without a look of its own starts from: the buddy's saved size and height and the bar's bubble.
    var baseLook: Look { baseLook(for: key) }
    func baseLook(for k: String) -> Look {
        var size = Double(defaultSize), offset = 0.0
        if let path, path == app.spritePath { size = Double(spriteHeight); offset = Double(spriteOffset) }
        else if let st = app.storedSettings(for: path) { size = st.size; offset = st.offset }
        return Look(size: size, offset: offset, bx: Double(app.walker.bubbleDX), by: Double(app.walker.bubbleDY), bs: Double(app.walker.bubbleScale), face: k == "walk" ? app.walkRow(for: path) : app.startRow(path, k), flip: app.walker.bubbleFlip, dx: 0)   // what the bar shows: the walk's own facing, side view for a variation with no saved direction
    }
    func applyLook(_ l: Look) {
        sizePt = CGFloat(l.size); offsetPt = CGFloat(l.offset); bubbleDX = CGFloat(l.bx); bubbleDY = CGFloat(l.by); bubbleScale = CGFloat(l.bs)
        facing = l.face; bubbleFlip = l.flip; shiftFrac = l.dx; shiftChanged = false; applyBubbleLook()
        syncBase = l; syncSpeed = speeds[key] ?? 1   // the group's reference: loading a look is not an edit
        facingChanged = false; sizeChanged = false; offsetChanged = false; bubbleChanged = false; scaleChanged = false
        refreshSave()
        sizeBar.value = l.size; offsetBar.value = l.offset; offsetBar.typeRange = key == "walk" ? nil : variantOffsetRange
        scaleSlider.doubleValue = l.bs; scaleValue.stringValue = String(format: "%.1f×", l.bs)
    }
    /// Moving to another variation: what was edited stays with the one it was edited on, the new one brings its own values.
    /// Which animations an edit reaches. The Bubble tab has its own scope (`bubbleAll`) and ignores the Buddy tab's selection, which comes back unchanged.
    var editScope: Set<String> { tab == 1 ? (bubbleAll ? Set(strip.keys.filter { has($0) }).union([key]) : [key]) : groupKeys }
    func groupSync() {
        guard let b = syncBase else { syncBase = draftLook; syncSpeed = speeds[key] ?? 1; return }
        let d = draftLook, sp = speeds[key] ?? 1
        defer { syncBase = d; syncSpeed = sp }
        let scope = editScope, bubbleOnly = tab == 1
        guard scope.count > 1, scope.contains(key) else { return }
        let changed = bubbleOnly ? (d.bx != b.bx || d.by != b.by || d.bs != b.bs || d.flip != b.flip) : d.size != b.size || d.offset != b.offset || d.dx != b.dx || d.bx != b.bx || d.by != b.by || d.bs != b.bs || d.flip != b.flip || sp != syncSpeed
        guard changed else { return }
        for k in scope where k != key && has(k) {
            var l = looks[k] ?? baseLook(for: k)
            if !bubbleOnly {
                if d.size != b.size, b.size > 0 { l.size = min(max(l.size * d.size / b.size, sizeRange.lowerBound), sizeRange.upperBound) }
                l.offset = min(max(l.offset + (d.offset - b.offset), variantOffsetRange.lowerBound), variantOffsetRange.upperBound)
                l.dx = min(max(l.dx + (d.dx - b.dx), -0.6), 0.6)
            }
            l.bx += d.bx - b.bx; l.by += d.by - b.by
            if d.bs != b.bs, b.bs > 0 { l.bs = min(max(l.bs * d.bs / b.bs, bubbleScaleRange.lowerBound), bubbleScaleRange.upperBound) }
            if d.flip != b.flip { l.flip = d.flip }
            looks[k] = l; dirtyLooks.insert(k)
            if !bubbleOnly { customStaged.insert(k); autoStaged.remove(k) }
            if !bubbleOnly, sp != syncSpeed, syncSpeed > 0 { speeds[k] = min(max((speeds[k] ?? 1) * sp / syncSpeed, 0.1), 4) }
        }
        placeGhosts()
    }

    // MARK: Selection (Finder style): click selects one, Cmd-click toggles, Shift-click selects a range, Cmd-A selects all. Edits apply to the whole selection.

    func selectAnimation(_ k: String, _ mods: NSEvent.ModifierFlags) {
        window?.makeFirstResponder(self)
        let order = strip.keys
        if mods.contains(.command) {
            var g = groupKeys.isEmpty ? Set([key]) : groupKeys
            if g.contains(k), g.count > 1 {
                g.remove(k); groupKeys = g
                if k == key, let n = order.first(where: { g.contains($0) }) { show(n, message: nil) }
                syncBase = draftLook; syncSpeed = speeds[key] ?? 1
            } else { g.insert(k); groupKeys = g; selAnchor = k; show(k, message: nil) }
        } else if mods.contains(.shift), let a = order.firstIndex(of: selAnchor ?? key), let b = order.firstIndex(of: k) {
            groupKeys = Set(order[min(a, b)...max(a, b)]); show(k, message: nil)
        } else { groupKeys = []; selAnchor = k; pick(k) }
        syncBase = draftLook; syncSpeed = speeds[key] ?? 1
        if groupKeys.count > 1 { say("Editing \(groupKeys.count) animations: size, height, place, bubble and speed changes go to all of them.") }
        refreshSave()
    }
    func selectAll() {
        let all = Set(strip.keys)
        guard all.count > 1 else { note("Only one animation to edit."); return }
        groupKeys = all; syncBase = draftLook; syncSpeed = speeds[key] ?? 1
        say("Editing all \(all.count) animations.")
        refreshSave()
    }
    func clearSelection() {
        guard groupKeys.count > 1 else { return }
        groupKeys = []; selAnchor = key; syncBase = draftLook; syncSpeed = speeds[key] ?? 1
        say("Editing \(Self.moodNames[key] ?? key) only."); refreshSave()
    }
    /// The animations an action applies to: the selection, or the one showing.
    var selectedKeys: Set<String> { groupKeys.count > 1 ? groupKeys : [key] }

    func switchLook(to k: String) {
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key); if facingChanged { faceEdited.insert(key) } }
        applyLook(lookFor(k))
    }

    /// A variation's bubble belongs to it only when the user gave it one (`bubbleCustom`); otherwise it shows the walk's, which is the bar's.
    func isBubbleCustom(_ k: String) -> Bool {
        k != "walk" && (bubbleEditedKeys.contains(k) || (savedBubbleCustom.contains(k) && !bubbleUncustom.contains(k)))
    }
    /// The look the studio shows for `k`: its own, with the bubble of the walk unless this variation is custom.
    func lookFor(_ k: String) -> Look {
        var l = looks[k] ?? baseLook(for: k)
        if k != "walk", !isBubbleCustom(k) { let w = looks["walk"] ?? baseLook(for: "walk"); l.bx = w.bx; l.by = w.by; l.bs = w.bs; l.flip = w.flip }
        return l
    }
    /// After a bubble edit: on a variation it becomes custom (or stops being, when put back on the walk's values); with All animations on, the edit goes to the
    /// walk, which is the bar's own bubble.
    func syncBubbleCustom() {
        guard key != "walk", bubbleChanged || scaleChanged else { return }
        let w = looks["walk"] ?? baseLook(for: "walk"), d = draftLook
        if tab == 1, bubbleAll {
            var nw = w; nw.bx = d.bx; nw.by = d.by; nw.bs = d.bs; nw.flip = d.flip
            if nw.bx != w.bx || nw.by != w.by || nw.bs != w.bs || nw.flip != w.flip { looks["walk"] = nw; dirtyLooks.insert("walk") }
            return
        }
        if d.bx == w.bx && d.by == w.by && abs(d.bs - w.bs) < 0.001 && d.flip == w.flip { bubbleEditedKeys.remove(key); bubbleUncustom.insert(key) }
        else { bubbleEditedKeys.insert(key); bubbleUncustom.remove(key) }
    }
    /// What this Pokémon has, in the sprite's own words: its moods, then its other animations. Nothing the pack does not carry.
    func animationItems() -> [(title: String, key: String)] {
        var items: [(String, String)] = []
        for s in PackState.allCases where has(s.rawValue) { items.append((Self.moodNames[s.rawValue] ?? s.rawValue, s.rawValue)) }
        for n in extras.keys.sorted() where n != "Hop" && n != "Charge" { items.append((n, "x:" + n)) }
        return items
    }

    /// Cuts one picture per animation from its own file (small, decoded once per Pokémon).
    func rebuildMenus() {
        let items = animationItems().map { it -> (title: String, key: String, image: CGImage?) in
            (it.title, it.key, file(it.key).flatMap { ThumbCache.first(of: $0, height: 96) })
        }
        thumbSrc = [:]; for it in items { if let i = it.image { thumbSrc[it.key] = i } }
        strip.tileReady = true
        let box = strip.tileBox(count: items.count)
        let tiles = items.map { it -> (title: String, key: String, image: CGImage?) in (it.title, it.key, it.image.flatMap { tileImage($0, key: it.key, box: box) }) }
        strip.fitMarks = Dictionary(uniqueKeysWithValues: items.compactMap { it in (app.lowFlag(path ?? "", it.key) == true ? (it.key, "At the lowest height") : (app.fitFlag(path ?? "", it.key) == true ? (it.key, "At the largest size") : nil)) })
        strip.set(tiles, current: key)
        thumbs = events(from: thumbSrc)
        strip.setImages([:], notes: Dictionary(uniqueKeysWithValues: items.map { ($0.key, "Shown at \(Int((relativeScale(of: $0.key) * 100).rounded()))% of Walk") }))
        rebuildEvents()
    }

    /// One row per event with the animations this Pokémon really has (nothing it lacks), "Usual" first.
    func rebuildEvents() {
        let items = animationItems()
        eventsPanel.emptyNote = items.count < 2 ? "This buddy has only one animation, so there is nothing to choose from. Pokémon packs with several animations work here." : nil
        eventsPanel.rows = EventSlots.all.map { slot in
            var opts = [EventsPanel.Option(key: nil, name: "Usual", image: nil)]
            for it in items where it.key != "sleep" && (it.key != "walk" || slot.allowsWalk) && !(slot.statesOnly && it.key.hasPrefix("x:")) {
                opts.append(EventsPanel.Option(key: it.key, name: it.title, image: thumbs[it.key]))
            }
            let cur = eventDraft[slot.id]
            return EventsPanel.Row(id: slot.id, title: slot.title, caption: slot.caption, options: opts, index: opts.firstIndex { $0.key == cur } ?? 0)
        }
        eventsPanel.rows += battleRows(items.map { (key: $0.key, title: $0.title) })
    }

    /// One row per move of this Pokémon (its battle moves), with the attack animations it has; "Usual" is what the game picks by itself.
    private func battleRows(_ items: [(key: String, title: String)]) -> [EventsPanel.Row] {
        eventsPanel.battleNote = "Battle moves are a Pokémon thing. This buddy fights with plain moves."
        guard let p = path, let id = app.speciesID(p) else { return [] }
        let all = EncounterData.species(in: Pokedex.folderURL())
        defer { EncounterData.reset() }
        guard let s = all.first(where: { $0.id == id }) else { eventsPanel.battleNote = "No battle data yet: run Scripts/fetch-pokemon.sh --encounters-only."; return [] }
        let extras = items.filter { $0.key.hasPrefix("x:") }.map { String($0.key.dropFirst(2)) }
        let moves = Array(s.moves.prefix(4))
        let auto = MoveAnimator.assign(moves, types: s.types, available: extras)
        eventsPanel.battleNote = extras.isEmpty ? "This Pokémon has no attack animations of its own, so it lunges." : nil
        guard !extras.isEmpty else { return [] }
        return moves.enumerated().map { i, m in
            var opts = [EventsPanel.Option(key: nil, name: "Auto: \(auto[i] ?? "lunge")", image: auto[i].flatMap { thumbs["x:" + $0] })]
            for n in MoveAnimator.usable(extras) { opts.append(EventsPanel.Option(key: "x:" + n, name: n, image: thumbs["x:" + n])) }
            let cur = eventDraft["move\(i + 1)"]
            return EventsPanel.Row(id: "move\(i + 1)", title: m.name.uppercased(), caption: "\(m.type) · power \(m.power)", options: opts, index: opts.firstIndex { $0.key == cur } ?? 0)
        }
    }

    func selectAnim(_ k: String) { strip.select(k) }

    // MARK: Staged undo (Cmd-Z), Revert, Reset to Auto

    func lookSnap() -> LookSnap {
        var l = looks, d = dirtyLooks
        if anyEdit { l[key] = draftLook; d.insert(key) }
        return LookSnap(looks: l, dirty: d, custom: customStaged, auto: autoStaged, speeds: speeds, group: groupKeys)
    }
    /// Remembers the state before an edit (bounded to 50); a run of the same kind of edit within a second counts as one.
    func pushLookUndo(_ kind: String) {
        let now = Date()
        if let p = lastPush, p.kind == kind, now.timeIntervalSince(p.at) < 1 { lastPush = (kind, now); return }
        lastPush = (kind, now)
        lookUndo.append(lookSnap()); if lookUndo.count > 50 { lookUndo.removeFirst() }
        lookRedo = []; refreshUndoState()
    }
    func restoreLook(_ snap: LookSnap) {
        looks = snap.looks; dirtyLooks = snap.dirty; customStaged = snap.custom; autoStaged = snap.auto; speeds = snap.speeds; groupKeys = snap.group
        applyLook(lookFor(key))
        spriteLayer.speed = paused ? 0 : Float(speeds[key] ?? 1); speedSteps.value = speeds[key] ?? 1
        show(key, message: nil, from: 0)
        fit(); refreshSave(); refreshUndoState()
    }
    func undoLooks() {
        guard let snap = lookUndo.popLast() else { note("Nothing to undo."); return }
        lookRedo.append(lookSnap()); lastPush = nil; restoreLook(snap); note("Undid the last change. Shift-⌘Z redoes it.")
    }
    func redoLooks() {
        guard let snap = lookRedo.popLast() else { note("Nothing to redo."); return }
        lookUndo.append(lookSnap()); lastPush = nil; restoreLook(snap); note("Redid the change.")
    }
    /// Throws the unsaved edits of this buddy away.
    func revert() {
        bubbleEditedKeys = []; bubbleUncustom = []
        loadSpeeds(); loadBarSettings()
        facingChanged = false
        show(key, message: nil); fit(); refreshSave()
        note("Reverted: back to what is saved.")
    }
    func revertTapped() {
        guard hasUnsaved else { note("Nothing to revert: there are no unsaved changes."); return }
        let snap = lookSnap(), sp = speeds
        revert()
        note("Reverted: back to what is saved.", undo: { [weak self] in
            guard let self else { return }
            self.speeds = sp; self.restoreLook(snap); self.note("Brought your edits back.")
        })
    }

    /// Reruns the app's own fit (the engine Sync uses) for these animations; staged until Save, undoable.
    func resetToAuto(_ keys: Set<String>) {
        guard let path, !keys.isEmpty, !editing, !priEditing else { return }
        pushLookUndo("auto")
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key) }
        var cur: [String: [Double]] = [:]
        for (k, l) in looks { cur[k] = [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx] }
        let bubble = [Double(app.walker.bubbleDX), Double(app.walker.bubbleDY), Double(app.walker.bubbleScale)]
        let wantWalk = keys.contains("walk")
        note("Re-syncing…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = self?.app.smartLooks(path, bubble: bubble, from: cur, refitWalk: wantWalk) ?? [:]
            DispatchQueue.main.async { self?.applyAuto(found, keys, path) }
        }
    }
    func applyAuto(_ found: [String: [Double]], _ keys: Set<String>, _ p: String) {
        guard path == p else { return }
        var n = 0
        for k in keys {
            guard let v = found[k], v.count >= 6, has(k) else { continue }
            var l = looks[k] ?? baseLook(for: k)
            l.size = v[0]; l.offset = v[1]; if v.count > 7 { l.dx = v[7] }
            looks[k] = l; dirtyLooks.insert(k); autoStaged.insert(k); customStaged.remove(k); n += 1
        }
        if n > 0 { applyLook(lookFor(key)); show(key, message: nil); fit() }
        refreshSave()
        note(n > 0 ? "Re-synced \(n)" : (found.isEmpty ? "Nothing to sync: no animations could be measured" : "Already in sync: nothing changed"), undo: n > 0 ? { [weak self] in self?.undoLooks() } : nil)
    }

    // MARK: Hover preview: a tile plays its animation while the pointer rests on it (a chain of one-shot timers, only while hovering)

    func hoverPlay(_ k: String, _ on: Bool) {
        hoverWork?.cancel(); hoverWork = nil
        if let old = hoverKey { strip.setPlayImage(old, nil) }
        hoverKey = nil; hoverSprite = nil
        guard on, tab == 0, !editing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let f = file(k) else { return }
        hoverKey = k
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.hoverKey == k, let sp = self.decode(f), sp.frames.count > 1 else { return }
            self.hoverSprite = sp; self.hoverIdx = 0; self.hoverTick()
        }
        hoverWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
    func hoverTick() {
        guard let k = hoverKey, let sp = hoverSprite, !sp.frames.isEmpty else { return }
        let i = hoverIdx % sp.frames.count
        strip.setPlayImage(k, tileImage(sp.frames[i], key: k, box: strip.tileBox(count: strip.keys.count)))
        let d = max(i < sp.delays.count ? sp.delays[i] : 0.1, 0.04)
        hoverIdx += 1
        let w = DispatchWorkItem { [weak self] in self?.hoverTick() }
        hoverWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: w)
    }

    // MARK: Move (drag the buddy)

    /// Freezes the buddy on its first picture so it can be dragged up / down (its height) and left / right; it stays until resumed.
    func enterMove(silent: Bool = false) {
        guard !editing, !priEditing, tab == 0, let pic = curPicture else { return }
        moveMode = true; moveButton.isOn = true
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spriteLayer.removeAnimation(forKey: "frames")
        spriteLayer.contents = pic.frames.first
        CATransaction.commit()
        if !silent { say("Every animation is frozen: drag \(buddyName.uppercased()) where it should stand, then pick the next one. Press MOVE again to play.") }
    }

    func exitMove() {
        guard moveMode else { return }
        moveMode = false; moveButton.isOn = false; moveDrag = nil
        if let pic = curPicture, let a = frameAnimation(for: pic) { spriteLayer.add(a, forKey: "frames") }
    }

    func refreshMarks() {
        var dirty = dirtyLooks; if anyEdit { dirty.insert(key) }
        var custom = Set<String>()
        for k in strip.keys where isCustom(k) { custom.insert(k) }
        strip.setMarks(custom: custom, dirty: dirty)
        sizeBar.state = tab == 0 && !editing ? (isCustom(key) ? "CUSTOM" : "AUTO") : nil
        refreshStatusAction()
    }
    func refreshStatusAction() {
        if let t = toastAction { dialogue.action = t.title; dialogue.onAction = t.run; return }
        if app.resyncRunning { dialogue.action = "Stop"; dialogue.onAction = { [weak self] in self?.resyncCommand() }; return }
        dialogue.action = nil; dialogue.onAction = nil
    }

    /// The one Re-sync command (the footer button). Animations selected on purpose (several: Cmd / Shift-click, Cmd-A) are refitted exactly, Custom ones
    /// included; with nothing selected on purpose the whole buddy is refitted and animations you made Custom by hand are kept. Staged until Save, with Undo.
    func resyncCommand() {
        if app.resyncRunning { app.cancelResync(); note("Stopping after this buddy…"); return }
        guard path != nil, !editing, !priEditing else { return }
        let all = strip.keys
        if all.count <= 1 { note("Nothing to sync: one animation"); return }
        if groupKeys.count > 1 { resetToAuto(groupKeys); return }
        let keep = Set(all.filter { !isCustom($0) })
        if keep.isEmpty { note("Everything here is custom: select animations to refit them"); return }
        resetToAuto(keep)
    }
    func refreshSyncButton() {
        if app.resyncRunning { syncButton.symbol = "stop.fill"; syncButton.tip = Tips.stopResync; syncButton.setAccessibilityLabel("Stop re-sync"); return }
        syncButton.symbol = "arrow.triangle.2.circlepath"; syncButton.setAccessibilityLabel("Re-sync")
        syncButton.tip = groupKeys.count > 1 ? Tips.resyncSelected(groupKeys.count) : Tips.resyncBuddy
    }

    /// A re-sync stored new looks for this buddy: show them (what was staged here is gone).
    func resynced(_ p: String) {
        guard path == p else { return }
        #if SELFTEST
        app.sizeCheckLater("sync")
        #endif
        dirtyLooks = []
        loadBarSettings(); show(key, message: nil); fit(); refreshSave()
    }

    /// Sizes and feet of every animation are matched to the walk's first picture, then the studio shows the new values (staged; used by the self-test).
    func syncSmart(wait: Bool = false) {
        guard let path else { return }
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key) }   // what was just edited on this one is not lost
        note("Measuring every animation…")
        let apply: ([String: [Double]]) -> Void = { [weak self] found in
            guard let self, self.path == path else { return }
            for (k, v) in found where v.count >= 6 {   // staged only: the floppy lights up, Save stores them (and the bar changes then)
                var l = self.looks[k] ?? self.baseLook(for: k)
                l.size = v[0]; l.offset = v[1]; if v.count > 7 { l.dx = v[7] }
                self.looks[k] = l; self.dirtyLooks.insert(k)
            }
            let n = found.count
            if n > 0 { self.applyLook(self.lookFor(self.key)); self.show(self.key, message: nil); self.fit() }
            self.refreshSave()
            let tweaked = found.keys.filter { self.app.fitFlag(path, $0) ?? false }.count
            self.note(n > 0 ? "Matched the size, stand height and sideways place of \(n) animations to the walk" + (tweaked > 0 ? " (\(tweaked) at the largest size)" : "") + ". Press Save to keep it." : "Nothing to sync (a plain picture has no other animations).")
        }
        if wait { apply(app.smartLooks(path)) } else { app.smartLooksAsync(path, done: apply) }   // the self-test waits for it
    }

    func toggleGhost(_ k: String) {
        if ghostKeys.contains(k) { ghostKeys.remove(k); ghostPics[k] = nil; ghostLayers.removeValue(forKey: k)?.removeFromSuperlayer() }
        else { ghostKeys.insert(k) }
        strip.setGhosts(ghostKeys)
        refreshGhosts()
        fit()
    }

    /// Decodes the first picture of every ghosted variation at the direction chosen for it (cheap: a few small GIFs).
    func refreshGhosts() {
        ghostPics = [:]
        let ref = art("walk", wide: false)?.sprite
        for k in ghostKeys.union(onion && key != "walk" ? ["walk"] : []) {
            guard has(k) else { continue }
            let look = looks[k] ?? baseLook(for: k)
            let a = art(k, face: look.face, wide: false) ?? art("walk", wide: false).map { ($0.sprite, $0.angled, $0.mirrored) }
            guard let a, let img = a.sprite.frames.first else { continue }
            ghostPics[k] = (img, a.mirrored, CGFloat(img.width), CGFloat(img.height), CGFloat(max(ref?.frames[0].height ?? img.height, 1)) / CGFloat(max(img.height, 1)))   // 1:1 with the bar: size is the whole picture's height, no content normalising
        }
        for (k, l) in ghostLayers where ghostPics[k] == nil || k == key { l.removeFromSuperlayer(); ghostLayers[k] = nil }
    }

    /// Positions the translucent copies like the bar would stand them (each with its own size, height and sideways place).
    func placeGhosts() {
        let k = Self.bubbleK, walkH = max(fitInfo.walkH, 1)
        for (g, pic) in ghostPics where g != key {
            let look = looks[g] ?? baseLook(for: g)
            let layer: CALayer
            if let l = ghostLayers[g] { layer = l } else {
                layer = CALayer(); layer.magnificationFilter = .nearest; layer.minificationFilter = .nearest; layer.opacity = 0.2
                layer.contents = pic.image
                ghostLayers[g] = layer
            }
            if layer.superlayer == nil {
                if spriteLayer.superlayer === canvas { canvas.insertSublayer(layer, below: spriteLayer) } else { canvas.addSublayer(layer) }
            }
            let scale = pic.ratio * CGFloat(look.size) * k / walkH
            layer.bounds = CGRect(x: 0, y: 0, width: pic.w * scale, height: pic.h * scale)
            let feet = barPt * k - CGFloat(look.offset) * k
            layer.position = CGPoint(x: canvas.bounds.width / 2 + CGFloat(look.dx) * layer.bounds.width, y: feet - layer.bounds.height / 2)
            layer.transform = pic.flip ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
            layer.isHidden = editing || priEditing
        }
    }

    /// The size bar column (value, fit dot, state pill) and the numbers behind the right-margin brackets, from the picture the stage really shows:
    /// the gap is the head's distance under the bar's top, the sink how far the lowest opaque pixel hangs under the yellow line, as a share of the drawn height.
    func refreshOverlap() {
        sizeBar.fitDot = nil; sizeBar.accessText = nil; guideInfo = nil
        guard tab == 0, !editing, !priEditing, let path, let a = app.shownArt(of: path, key, face: facing), let m = LookSolver.measure(file: a.file, mirror: a.mirror), spriteLayer.bounds.height > 1 else { sizeBar.tip = Tips.size; return }
        let ck = "\(path)|\(key)|\(a.file)|\(a.mirror ? 1 : 0)|\(m.frameCount)"
        guard let set = fitPicsCache[ck] else {
            requestFitPics(ck, path: path, key: key, art: m)
            readout(LookSolver.pictures(of: firstPictureOnly(m)), count: m.frameCount, name: nil)   // until the whole set is measured: the shown picture, as before
            return
        }
        readout(set.pics, count: set.count, name: ck)
    }

    /// `m` reduced to the picture on stage (the reading used while the per-picture set is still being measured).
    func firstPictureOnly(_ m: ArtMetrics) -> ArtMetrics {
        var f = m; f.frameTops = [m.firstTop]; f.frameBottoms = [m.firstBottom]; f.frameIndices = [0]; return f
    }

    /// Gap and overlap over the pictures that matter, at the staged size and height: arithmetic only (nothing is measured here).
    func readout(_ pics: [LookSolver.FitPic], count: Int, name: String?) {
        let r = LookSolver.achieved(pics: pics, size: Double(sizePt), offset: Double(offsetPt), barPt: Double(barPt))
        let headY = -r.top, lowY = Double(barPt) - LookSolver.yellowLine - r.bottomEdge
        let gapWarn = headY < app.topMargin - 0.5, sinkWarn = r.overlap > app.maxOverlap + 0.005
        guideInfo = GuideInfo(headY: headY, lowY: lowY, gap: headY, overlap: r.overlap, height: Double(offsetPt), gapWarn: gapWarn, sinkWarn: sinkWarn, headPic: r.topName, ovPic: r.ovName, pictures: count)
        sizeBar.unit = "pt"; sizeBar.fitDot = !(gapWarn || sinkWarn)
        let pct = Int((r.overlap * 100).rounded())
        let where_ = count > 1 ? ", head at picture \(r.topName) of \(count)" : ""
        sizeBar.accessText = "\(Int(sizePt.rounded())) points, \(isCustom(key) ? "custom" : "auto"), \(pct) percent below the bar, gap \(String(format: "%.1f", headY)) points\(where_)"
        sizeBar.tip = headY < 0 ? Tips.sizeHeadOver : (count > 1 ? Tips.sizePeak(head: r.topName, low: r.ovName, count: count, pct: pct, gap: headY) : Tips.sizeReadout(pct, headY, Double(offsetPt)))
    }

    /// Measures every picture of the shown animation once (off the main thread), then redraws the readout. The walk uses exactly the pictures the solver fits.
    func requestFitPics(_ ck: String, path: String, key k: String, art m: ArtMetrics) {
        guard !fitPicsPending.contains(ck) else { return }
        fitPicsPending.insert(ck)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pics = k == "walk" ? (self?.app.walkFitPictures(path) ?? LookSolver.pictures(of: m)) : LookSolver.pictures(of: m)
            DispatchQueue.main.async {
                guard let self else { return }
                self.fitPicsPending.remove(ck)
                self.fitPicsCache[ck] = (pics, m.frameCount)
                self.refreshOverlap(); self.rebuildGuides()
            }
        }
    }

    // MARK: Metrics in the right margin (brackets: gap above the head, sink below the bar)

    var gutterRect: CGRect { let x0 = canvas.frame.maxX; return CGRect(x: x0, y: canvas.frame.minY, width: max(sizeBar.frame.minX - 8 - x0, 0), height: canvas.frame.height) }
    var guidesOK: Bool { showBar && tab == 0 && !editing && !priEditing && gutterRect.width >= 40 && guideInfo != nil }
    /// Draws the extension lines and brackets. They live only right of the canvas (the buddy is clipped by it), so a wide sprite never covers them.
    func rebuildGuides() {
        guideLayer.sublayers = nil
        guideLayer.removeFromSuperlayer(); arena.addSublayer(guideLayer)   // always above the canvas, so a wide picture never covers the brackets
        guideLayer.frame = arena.bounds
        guard guidesOK, let g = guideInfo else { guideLayer.isHidden = true; return }
        guideLayer.isHidden = false; guideLayer.opacity = 1
        let k = Self.bubbleK, gut = gutterRect, top = canvas.frame.minY
        let startX = min(canvas.frame.minX + spriteLayer.frame.maxX + 4, canvas.frame.maxX)
        let bx = gut.minX + 8 + 1.5
        func yy(_ barPts: Double) -> CGFloat { top + CGFloat(barPts) * k }
        let gapY = (yy(0) + yy(g.headY)) / 2, sinkY = (yy(Double(barPt) - LookSolver.yellowLine) + yy(g.lowY)) / 2
        var gapShift: CGFloat = 0, sinkShift: CGFloat = 0
        if g.overlap > 0.0001, abs(gapY - sinkY) < 10 { if gapY <= sinkY { sinkShift = 10 - abs(gapY - sinkY) } else { gapShift = 10 - abs(gapY - sinkY) } }
        func bracket(_ y1: CGFloat, _ y2: CGFloat, _ text: String, warn: Bool, shift: CGFloat) {
            let c = (warn ? NSColor.systemOrange : NSColor.white.withAlphaComponent(0.92)).cgColor
            let ext = CAShapeLayer(), ep = CGMutablePath()
            for y in [y1, y2] where startX < bx - 4 { ep.move(to: CGPoint(x: startX, y: y)); ep.addLine(to: CGPoint(x: bx, y: y)) }
            ext.path = ep; ext.strokeColor = c.copy(alpha: 0.55); ext.fillColor = nil; ext.lineWidth = 1; ext.lineDashPattern = [3, 3]
            guideLayer.addSublayer(ext)
            let br = CAShapeLayer(), bp = CGMutablePath()
            bp.move(to: CGPoint(x: bx - 3, y: y1)); bp.addLine(to: CGPoint(x: bx + 3, y: y1)); bp.move(to: CGPoint(x: bx, y: y1)); bp.addLine(to: CGPoint(x: bx, y: y2))
            bp.move(to: CGPoint(x: bx - 3, y: y2)); bp.addLine(to: CGPoint(x: bx + 3, y: y2))
            br.path = bp; br.strokeColor = c; br.fillColor = nil; br.lineWidth = 1.5
            guideLayer.addSublayer(br)
            let t = CATextLayer(); t.string = text; t.fontSize = 9; t.font = NSFont.monospacedSystemFont(ofSize: 9, weight: .heavy); t.foregroundColor = c; t.contentsScale = 2
            t.shadowColor = NSColor.black.cgColor; t.shadowOpacity = 0.5; t.shadowRadius = 1; t.shadowOffset = .zero
            t.frame = CGRect(x: bx + 7, y: (y1 + y2) / 2 - 6 + shift, width: max(sizeBar.frame.minX - 4 - (bx + 7), 10), height: 12)
            guideLayer.addSublayer(t)
        }
        if abs(g.gap) * Double(k) >= 1 { bracket(yy(0), yy(g.headY), String(format: "%.1f", g.gap), warn: g.gapWarn || g.gap < 0, shift: gapShift) }
        if g.overlap > 0.0001 { bracket(yy(Double(barPt) - LookSolver.yellowLine), yy(g.lowY), "\(Int((g.overlap * 100).rounded()))%", warn: g.sinkWarn, shift: sinkShift) }
    }
    /// Gutter too narrow for brackets: the numbers go to the status line instead (only with the window guide on).
    func pokeGuides() {
        if showBar, tab == 0, !editing, !priEditing, guideInfo != nil, gutterRect.width < 40 { note(readoutText().0) }
    }

    func fit() {
        CATransaction.begin(); CATransaction.setDisableActions(true)   // placing the buddy never slides it from the corner
        defer { CATransaction.commit() }
        if !editing { scheduleTiles() }
        let k = Self.bubbleK
        let pic = fitInfo
        let scale = pic.ratio * sizePt * k / max(pic.walkH, 1)
        spriteLayer.bounds = CGRect(x: 0, y: 0, width: pic.frameW * wideFactor * scale, height: pic.frameH * scale)
        let feet = barPt * k - offsetPt * k   // the bar's bottom, not the box's: the box reaches lower
        spriteLayer.position = CGPoint(x: canvas.bounds.width / 2 + CGFloat(shiftFrac) * spriteLayer.bounds.width / wideFactor, y: feet - spriteLayer.bounds.height / 2)
        let side = 16 * k * bubbleScale
        // The bubble is anchored at the WALK's size and stand height (the staged walk look), never at the shown variation's: picking another variation
        // does not move it. Only a custom variation's own nudge (bubbleDY, bubbleDX) differs.
        let wLook = key == "walk" ? nil : (looks["walk"] ?? baseLook(for: "walk"))
        let wSize = wLook.map { CGFloat($0.size) } ?? sizePt, wOff = wLook.map { CGFloat($0.offset) } ?? offsetPt
        let room = barPt - wOff
        let bottom = (min(wSize, room) - 17 + bubbleDY) * k
        let walkFeet = barPt * k - wOff * k
        bubbleLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        for l in bubbleLayer.sublayers ?? [] { l.bounds = bubbleLayer.bounds; l.position = CGPoint(x: side / 2, y: side / 2) }
        let sgn: CGFloat = bubbleFlip ? -1 : 1   // mirrored: the tail is on the other side and so is the nudge
        bubbleLayer.position = CGPoint(x: canvas.bounds.width / 2 + sgn * (bubbleDX * k + 0.1 * side), y: walkFeet - bottom - side / 2)
        placeGhosts()
        refreshOverlap(); rebuildGuides()
        let sig = [sizePt, offsetPt]
        if let l = lastGuideSig, l != sig { pokeGuides() }
        lastGuideSig = sig
    }

    func placeBubble() { fit() }

    /// Shows the chosen symbol in the preview bubble and mirrors its frame when Flip is on (the glyph keeps facing forward).
    func applyBubbleLook() {
        guard let art = Bubble.named(symbol) ?? Bubble.exclaimArt else { return }
        bubbleLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        for (i, img) in [art.frame, art.glyph].enumerated() {
            let l = CALayer(); l.bounds = bubbleLayer.bounds; l.position = CGPoint(x: bubbleLayer.bounds.midX, y: bubbleLayer.bounds.midY); l.contents = img
            l.magnificationFilter = .nearest; l.minificationFilter = .nearest
            if i == 0, bubbleFlip { l.transform = CATransform3DMakeScale(-1, 1, 1) }
            bubbleLayer.addSublayer(l)
        }
        flipChip.isOn = bubbleFlip
    }
}
