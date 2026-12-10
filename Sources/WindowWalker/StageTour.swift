import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    func installHelpMonitor() {
        guard helpMonitor == nil else { return }
        helpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] e in
            guard let self, let w = self.window, e.window === w else { return e }
            guard e.type == .rightMouseDown || e.modifierFlags.contains(.control) else { return e }
            return self.showHelp(for: e.locationInWindow, event: e) ? nil : e
        }
    }
    func removeHelpMonitor() { if let m = helpMonitor { NSEvent.removeMonitor(m) }; helpMonitor = nil; Tip.hide() }
    /// Shows the help of the control under `windowPoint`. Returns false when there is nothing to say there.
    @discardableResult
    func showHelp(for windowPoint: NSPoint, event: NSEvent? = nil) -> Bool {
        guard let w = window, let content = w.contentView, var v = content.hitTest(windowPoint) else { return false }
        if let sv = v as? StageView, let t = sv.ringHelp(at: windowPoint) { Tip.show(t, from: sv); return true }
        while !(v is TipView) { guard let up = v.superview else { return false }; v = up }
        let tv = v as! TipView
        if let tile = tv as? FilmTile, let c = tile.onContext, let event { c(event); return true }
        guard let text = tv.tipText(at: tv.convert(windowPoint, from: nil)), !text.isEmpty else { return false }
        Tip.show(text, from: tv)
        return true
    }
    /// The tile's menu: Edit sprite frames, Reset to Auto, Select only this, Help.
    func showTileMenu(_ k: String, _ tile: FilmTile, _ e: NSEvent) {
        menuHolders = []
        let m = NSMenu(); m.autoenablesItems = false
        func add(_ title: String, _ run: @escaping () -> Void) {
            let h = MenuAction(run); menuHolders.append(h)
            let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""); it.target = h; m.addItem(it)
        }
        // Edit sprite frames…: this tile becomes the only selection and the shown animation, then the frame editor opens (never on a group).
        let canEdit = !editing && !priEditing && has(k) && file(k).flatMap { decode($0) }.map { !$0.frames.isEmpty } == true
        add("Edit sprite frames…") { [weak self] in self?.selectAnimation(k, []); self?.enterEditor() }
        if let it = m.items.last { it.isEnabled = canEdit; it.toolTip = canEdit ? Tips.editFrames : Tips.editFramesOff }
        m.addItem(.separator())
        add("Reset to Auto") { [weak self] in self?.resetToAuto([k]) }
        add("Select only this") { [weak self] in self?.selectAnimation(k, []) }
        m.addItem(.separator())
        add("Help") { [weak tile] in if let tile, let t = tile.tipText(at: NSPoint(x: tile.bounds.midX, y: tile.bounds.midY)) { Tip.show(t, from: tile) } }
        NSMenu.popUpContextMenu(m, with: e, for: tile)
    }
    func showHelpHintOnce() {
        guard stored(UserDefaults.standard.object(forKey: "seenHelpHint"), 0...1, 0) < 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.window != nil, self.tourStep < 0 else { return }
            UserDefaults.standard.set(1, forKey: "seenHelpHint")
            self.note("Right-click any control for help; right-click a tile for its menu")
        }
    }
    /// Settings > Help > Replay hints: shows the right-click hint again now (and the first-run hint again at the next open).
    func replayHints() {
        UserDefaults.standard.set(0, forKey: "seenHelpHint")
        note("Right-click any control for help; right-click a tile for its menu")
    }

    func startTour() { tourStep = 0; showTourStep() }
    /// The ? button, the ? key, Actions > Show the tour and Settings > Help: starts the tour from the Buddy tab without touching saved data.
    func replayTour() {
        guard !editing, !priEditing else { note("Leave the editor first, then replay the tour."); return }
        tourReplay = true
        if tab != 0 { setTab(0) }
        startTour()
    }
    func showTourStep() {
        guard tourStep >= 0, tourStep < Self.tourSteps.count else { endTour(); return }
        tourText.stringValue = "\(tourStep + 1)/3  " + Self.tourSteps[tourStep]
        tourNext.title = tourStep == Self.tourSteps.count - 1 ? "GOT IT" : "NEXT"
        tourCard.isHidden = false; tourSkip.isHidden = false
        addSubview(tourCard, positioned: .above, relativeTo: nil)
        needsLayout = true
    }
    func tourAdvance() { tourStep += 1; showTourStep() }
    func endTour() {
        tourStep = -1; tourCard.isHidden = true; tourSkip.isHidden = true
        if !tourReplay { UserDefaults.standard.set(1, forKey: "seenStudioTour") }
        tourReplay = false
    }
    func layoutTour(_ w: CGFloat) {
        guard tourStep >= 0 else { return }
        let h: CGFloat = 62, cw = w - 40
        let y: CGFloat = [topH + 50, topH + groundTop - h - 8, topH + sceneH - h - 8][min(tourStep, 2)]
        tourCard.frame = NSRect(x: 20, y: y, width: cw, height: h)
        tourText.frame = NSRect(x: 12, y: 8, width: cw - 24 - 84 - 58, height: h - 16)
        tourNext.frame = NSRect(x: cw - 12 - 76, y: (h - 28) / 2, width: 76, height: 28)
        tourSkip.frame = NSRect(x: cw - 12 - 76 - 6 - 52, y: (h - 28) / 2, width: 52, height: 28)
    }
}
