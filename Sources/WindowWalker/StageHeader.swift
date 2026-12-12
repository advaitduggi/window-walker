import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    // MARK: Browsing and saving

    /// The previous / next Pokémon in the same folder (franchise) as the one showing.
    /// Shiny was switched: the same animation again, from the other set of pictures (staged edits and looks stay, they are shared).
    func shinyRefresh() {
        shinyButton.isOn = app.isShiny(path)
        if !editing, has(key) { show(key, message: nil) }
        needsLayout = true
    }

    func step(_ d: Int) { if editing { return }; askUnsaved { [weak self] in self?.doStep(d) } }
    func doStep(_ d: Int) {
        guard let path else { return }
        let group = app.spriteGroups().first { $0.files.contains { $0.path == path } }?.files ?? []
        guard let i = group.firstIndex(where: { $0.path == path }), !group.isEmpty else { return }
        self.path = group[(i + d + group.count) % group.count].path
        loadSpeeds(); loadBarSettings()
        facingChanged = false
        rebuildExtras()
        show("walk", message: "A wild \(buddyName.uppercased()) appeared!", flashIt: true)
        ensureBuddyLooks()
    }

    /// A buddy opened in the studio always has its looks: solved and stored at once if it has none, then shown (unless the user already edited something).
    func ensureBuddyLooks() {
        guard let p = path else { return }
        app.ensureLooks(p) { [weak self] in
            guard let self, self.path == p, self.dirtyLooks.isEmpty, !self.anyEdit else { return }
            self.loadBarSettings(); self.show(self.key, message: nil); self.fit()
        }
    }

    /// Shows another Pokémon in the studio (asks about unsaved changes first). The bar keeps whoever is out.
    func showBuddy(_ newPath: String) {
        guard newPath != path, !editing, !priEditing else { return }
        askUnsaved { [weak self] in self?.doShowBuddy(newPath) }
    }
    func doShowBuddy(_ newPath: String) {
        self.path = newPath
        loadSpeeds(); loadBarSettings()
        facingChanged = false
        rebuildExtras()
        show("walk", message: "A wild \(buddyName.uppercased()) appeared!", flashIt: true)
        ensureBuddyLooks()
    }

    /// Puts what is shown on the real buddy: the Pokémon, the walking angle and the animation speeds.
    func save() {
        guard path != nil, !savingNow else { return }
        savingNow = true
        saveButton.dim = false; saveButton.busy = true   // a progress circle while it saves
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            self.performSave()
            self.saveButton.busy = false
            self.saveButton.icon = PixelButton.tick; self.saveButton.dim = false; self.saveButton.dot = false   // then a tick for a moment
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                self.savingNow = false
                self.refreshSave()
            }
        }
    }

    func performSave() {
        #if SELFTEST
        defer { app.sizeCheckLater("save") }
        #endif
        if priEditing { app.setReactionPriority(priOrder); priOriginal = priOrder; note("Priority saved"); return }
        if let path, eventDraft != app.eventChoices(for: path) { app.setEventChoices(path, eventDraft) }   // the Events pane's picks
        if editing { performSaveFrames(); return }   // in the frame editor the same button saves that animation's picture edits
        guard let path else { return }
        if anyEdit { looks[key] = draftLook; dirtyLooks.insert(key); if facingChanged { faceEdited.insert(key) } }
        for k in dirtyLooks { if let l = looks[k] { app.setVariantLook(path: path, key: k, values: [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx]) } }
        if !bubbleEditedKeys.isEmpty || !bubbleUncustom.isEmpty {   // which variations keep a bubble of their own
            var c = app.bubbleCustomKeys(path); c.formUnion(bubbleEditedKeys); c.subtract(bubbleUncustom); app.setBubbleCustom(path, c)
        }
        bubbleEditedKeys = []; bubbleUncustom = []
        // The walk variation is the one that crosses the bar, so its values also go to the real buddy.
        let w = dirtyLooks.contains("walk") ? looks["walk"] : nil
        // The mirrored side view takes over from Flip Direction: with art for it the bar uses that art, without it the buddy walks flipped.
        // Any direction works the same way: with art of its own the bar uses it; without, the buddy wears the opposite direction's art and walks flipped.
        let wf = w?.face ?? 2, angles = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
        let ownArt = wf == 2 || FileManager.default.fileExists(atPath: angles.appendingPathComponent("walk-\(wf).gif").path)
        let mirrored = w != nil && !ownArt
        let barFacing = mirrored ? Self.mirrorRow(wf) : wf
        app.savePreview(path: path, facing: w != nil ? (barFacing == 2 || FileManager.default.fileExists(atPath: angles.appendingPathComponent("walk-\(barFacing).gif").path) ? barFacing : 2) : nil, speeds: speeds, bubble: w.map { (CGFloat($0.bx), CGFloat($0.by)) }, bubbleScale: w.map { CGFloat($0.bs) }, size: w.map { CGFloat($0.size) }, offset: w.map { CGFloat($0.offset) }, bubbleFlip: w?.flip)
        if w != nil, path == app.spritePath { app.setFlip(mirrored) }
        for k in autoStaged { if let l = looks[k] { app.setAutoRecord(path, k, [l.size, l.offset, l.bx, l.by, l.bs, Double(l.face), l.flip ? 1 : 0, l.dx]) } }   // reset to Auto: what is saved is what the app fitted
        if autoStaged.contains("walk") { app.clearUserSized(path) }
        autoStaged = []; customStaged = []
        dirtyLooks = []; faceEdited = []; shiftChanged = false; facingChanged = false; bubbleChanged = false; scaleChanged = false; sizeChanged = false; offsetChanged = false
        reloadCaches(); refreshSave()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { typer?.invalidate(); typer = nil; removeHelpMonitor(); return }
        installHelpMonitor()
        if !started { started = true; showHelpHintOnce(); attachResync(); refreshSyncButton(); refreshStatusAction(); rebuildExtras(); layout(); appear(); if stored(UserDefaults.standard.object(forKey: "seenStudioTour"), 0...1, 0) < 1 { startTour() } }
    }

    func setTab(_ i: Int) {
        if moveMode { exitMove() }   // another pane: the animation resumes
        tab = i
        for (n, c) in tabChips.enumerated() { c.isOn = n == i }
        let was = tab
        let bubble: [NSView] = [scaleLabel, scaleSlider, scaleValue, bubbleReset, flipChip, symStrip, symPrev, symNext, animPrev, animNext, allChip, bubbleState]
        [strip, stripPrev, stripNext].forEach { $0.isHidden = i != 0 }   // the bubble tab swaps the animation strip for the symbols
        if !editing && !priEditing { barToggle.isHidden = i == 2; [speedSteps, sizeBar].forEach { $0.isHidden = i != 0 } }   // the Bubble tab owns only bubble controls   // the Events pane covers the stage; keep the header and footer zones only
        refreshOverlap()
        syncButton.isHidden = i != 0 || editing || priEditing; moveButton.isHidden = true; dialLayer.isHidden = i != 0   // Move is retired: drag the buddy
        bubbleLayer.isHidden = i == 2 || editing || priEditing   // the bubble shows fully in the bubble editor and faintly beside the buddy (click it to open the editor)
        bubbleLayer.opacity = i == 1 ? 1 : 0.45
        if !editing && !priEditing { priorityButton.isHidden = i != 1 }
        if i == 2 { addSubview(eventsPanel, positioned: .above, relativeTo: nil); eventsPanel.frame = NSRect(x: 0, y: topH, width: bounds.width, height: sceneH) }
        eventsPanel.isHidden = i != 2
        groupChip.isHidden = i != 0; actionsButton.isHidden = true   // buddy-only: the Bubble tab has its own scope switch
        bubble.forEach { $0.isHidden = i != 1 }
        rebuildGuides()
        refreshBubbleChrome()
        if i == 1, was != 1 { say(bubbleScopeText) }
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    /// Asks what to do with unsaved changes; false = stay.
    func confirmLeave() -> Bool {
        guard hasUnsaved else { return true }
        let a = NSAlert()
        a.messageText = "Save your changes?"
        a.informativeText = "You changed \(buddyName) and have not saved it to the menu bar yet."
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: performSave(); return true
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func refreshSave() {
        guard !savingNow else { return }
        groupSync()
        if sizeChanged || offsetChanged || shiftChanged || facingChanged { customStaged.insert(key); autoStaged.remove(key) }   // a bubble edit does not make the buddy Custom
        syncBubbleCustom()
        let dirty = hasUnsaved
        saveButton.icon = PixelButton.floppy
        saveButton.dim = !dirty
        saveButton.dot = dirty
        revertButton.isHidden = !dirty || editing || priEditing
        revertButton.tip = Tips.revert
        saveButton.tip = dirty ? Tips.save : Tips.saveClean
        refreshMarks(); refreshBubbleChrome()
    }

    func reloadCaches() {
        fitPicsCache = [:]   // looks, links or frame edits may have changed what the readout measures
        savedCache = app.variantLooks(for: path)
        autoCache = app.autoRecord(path ?? "")
        userSizedCache = path.map { app.isUserSized($0) } ?? false
        savedBubbleCustom = app.bubbleCustomKeys(path)
    }
    /// Auto = the app fitted it (saved look equals what it wrote); Custom = changed by hand.
    func isCustom(_ k: String) -> Bool {
        if autoStaged.contains(k) { return false }
        if customStaged.contains(k) { return true }
        if k == "walk", userSizedCache { return true }
        guard let saved = savedCache[k], saved.count > 1 else { return false }
        guard let rec = autoCache[k], rec.count > 1 else { return true }
        func sh(_ a: [Double]) -> Double { a.count > 7 ? a[7] : 0 }
        return !(abs(saved[0] - rec[0]) < 0.06 && abs(saved[1] - rec[1]) < 0.06 && abs(sh(saved) - sh(rec)) < 0.002)
    }
}
