import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    /// The groups of buttons on the right of the tool row, left to right (what is hidden is skipped, so nothing leaves a hole).
    var rightGroups: [[NSView]] {
        if editing { return [[dupButton, delButton, resetFrameButton], [undoButton, redoButton]] }   // picture actions, a divider, then Undo / Redo (the whole session)
        if priEditing { return [[priReset]] }
        switch tab {
        case 0: return [[undoButton, redoButton], [groupChip]]   // Re-sync is the left slot; the three-dot menu is gone
        case 1: return [[undoButton, redoButton], [bubbleReset, allChip]]   // Bubble tab: Undo / Redo | Reset, All animations at the right edge
        default: return []
        }
    }

    /// Footer zone: one tool row (context action | centre | groups) and the status line. The right groups are laid out from `rightGroups`, right to left
    /// with a fixed gap and a divider between groups; the character and bubble tabs end with the same two-button group, so Group sits at the same x on both.
    func layoutFooter(_ w: CGFloat) {
        let top = topH + sceneH + 8, by = top + (rowH - btnH) / 2
        dividers.forEach { $0.isHidden = true }
        var cursor = w, placed = false, d = 0
        for g in rightGroups.reversed() {
            let vs = g.filter { !$0.isHidden }
            if vs.isEmpty { continue }
            if placed, d < dividers.count {
                dividers[d].frame = NSRect(x: cursor - groupGap / 2, y: by + 2, width: 1, height: btnH - 4); dividers[d].isHidden = false; d += 1
                cursor -= groupGap
            }
            for v in vs.reversed() { v.frame = NSRect(x: cursor - btnW, y: by, width: btnW, height: btnH); cursor -= btnW + btnGap }
            cursor += btnGap
            placed = true
        }
        let rightEdge = cursor - (placed ? groupGap : 0)
        syncButton.frame = NSRect(x: 0, y: by, width: btnW, height: btnH)
        // Bubble tab, left to right: Default / Custom readout | Bubble size [slider] 1.2x | Flip | (spare room) | Undo Redo | Reset All animations.
        // The slider takes the room that is left (never under 30 pt). In a narrow window the readout goes first, then the size label, never a button.
        if tab == 1, !priEditing {
            let limit = rightEdge - 8, stW: CGFloat = 52 + btnGap, labW: CGFloat = 74, valW: CGFloat = 44, flipW = btnW + btnGap, minSlider: CGFloat = 30
            let avail = limit - 4
            let showState = avail >= stW + labW + valW + flipW + minSlider, showLabel = avail >= labW + valW + flipW + minSlider
            bubbleState.isHidden = !showState; scaleLabel.isHidden = !showLabel
            var x: CGFloat = 4
            if showState { bubbleState.frame = NSRect(x: x, y: by + 6, width: 52, height: 16); x += stW }
            if showLabel { scaleLabel.frame = NSRect(x: x, y: by + 6, width: 70, height: 16); x += labW }
            let sliderW = max(limit - x - valW - flipW, minSlider)
            scaleSlider.frame = NSRect(x: x, y: by + 2, width: sliderW, height: 24); x += sliderW + 8
            scaleValue.frame = NSRect(x: x, y: by + 6, width: 36, height: 16); x += valW
            flipChip.frame = NSRect(x: x, y: by, width: btnW, height: btnH)
        }
        // The status line: the dialogue, the sync note and the "edited together" messages share it. It is the first thing to go in a narrow window.
        dialogue.frame = NSRect(x: 4, y: top + rowH + 2, width: max(w - 8, 0), height: statusH)
        dialogue.isHidden = w < 360 || editing
        placeReadouts()
        if !editing && !priEditing { priorityButton.isHidden = tab != 1 }   // the frame editor opens from an animation tile's right-click menu
        layoutUnsavedBar(w, top: top); layoutTour(w)
    }

    // MARK: The unsaved-changes bar (not a dialog): Save | Revert | Keep editing

    func askUnsaved(_ then: @escaping () -> Void) {
        guard hasUnsaved else { then(); return }
        pendingLeave = then
        buildUnsavedBar()
        unsavedBar.isHidden = false
        addSubview(unsavedBar, positioned: .above, relativeTo: nil)
        needsLayout = true
    }
    func buildUnsavedBar() {
        unsavedBar.subviews.forEach { $0.removeFromSuperview() }
        let t = NSTextField(labelWithString: "Unsaved changes"); t.font = .monospacedSystemFont(ofSize: 11, weight: .heavy); t.textColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        t.frame = NSRect(x: 12, y: 14, width: 130, height: 16); unsavedBar.addSubview(t)
        func chip(_ title: String, _ x: CGFloat, _ w: CGFloat, _ f: @escaping () -> Void) {
            let b = PixelButton(title: title); b.frame = NSRect(x: x, y: 8, width: w, height: 28); b.onTap = f; unsavedBar.addSubview(b)
        }
        chip("SAVE", 150, 64) { [weak self] in self?.finishUnsaved { $0.performSave() } }
        chip("REVERT", 220, 76) { [weak self] in self?.finishUnsaved { $0.revert() } }
        chip("KEEP EDITING", 302, 118) { [weak self] in self?.dismissUnsavedBar() }
    }
    func finishUnsaved(_ act: (StageView) -> Void) {
        act(self)
        let go = pendingLeave; pendingLeave = nil
        unsavedBar.isHidden = true
        go?()
    }
    func dismissUnsavedBar() { pendingLeave = nil; unsavedBar.isHidden = true }
    func layoutUnsavedBar(_ w: CGFloat, top: CGFloat) { unsavedBar.frame = NSRect(x: 0, y: top, width: w, height: rowH) }
    /// The window asks to close: with unsaved edits the bar shows instead and the window stays.
    func requestClose() -> Bool {
        guard hasUnsaved else { return true }
        askUnsaved { [weak self] in self?.window?.close() }
        return false
    }

    // MARK: Actions menu

    /// The Actions menu's rows for the current state. Items that cannot apply are left out (never greyed). `nil` = a divider.
    func actionItems() -> [ActionItem?] {
        var groups: [[ActionItem]] = []
        var g1: [ActionItem] = []
        if app.canUndoResync {
            let n = app.resyncBackupCount
            g1.append(ActionItem(id: "undo", icon: "arrow.uturn.backward", title: "Undo re-sync (\(n))", tip: Tips.undoResync, shortcut: nil, toggle: nil) { [weak self] _ in
                guard let self else { return }
                let n = self.app.undoResync(); self.note(n > 0 ? "Put back \(n) buddies" : "Nothing to undo")
            })
        }
        g1.append(ActionItem(id: "resyncAll", icon: "arrow.triangle.2.circlepath.circle", title: "Re-sync all buddies…", tip: Tips.resyncAll, shortcut: nil, toggle: nil) { [weak self] _ in self?.askResyncAll() })
        groups.append(g1)
        var g3: [ActionItem] = []
        if tab == 1 && !priEditing { g3.append(ActionItem(id: "priority", icon: "list.number", title: "Edit priority…", tip: Tips.editPriority, shortcut: nil, toggle: nil) { [weak self] _ in self?.enterPriority() }) }
        groups.append(g3)
        var out: [ActionItem?] = []
        for g in groups where !g.isEmpty { if !out.isEmpty { out.append(nil) }; out += g.map { Optional($0) } }
        return out
    }

    func showActions() {
        if let p = actionsPop, p.isShown { p.close(); return }
        let view = ActionsMenuView(items: actionItems())
        view.reload = { [weak self, weak view] in view?.items = self?.actionItems() ?? [] }
        view.finish = { [weak self] in self?.actionsPop?.close() }
        let vc = NSViewController(); vc.view = view
        let pop = NSPopover()
        pop.contentViewController = vc; pop.behavior = .transient; pop.animates = false
        pop.appearance = Theme.light
        actionsPop = pop
        let edge: NSRectEdge = actionsButton.isFlipped ? .minY : .maxY   // opens upward from the footer, so it never covers the tool row
        pop.show(relativeTo: actionsButton.bounds, of: actionsButton, preferredEdge: edge)
        view.window?.makeFirstResponder(view)
    }
    /// "Re-sync all buddies…": a short choice on the bar over the tool row (not a dialog), then the run with progress and Stop on the status line.
    func askResyncAll() {
        guard !app.resyncRunning else { note("Already running"); return }
        askUnsaved { [weak self] in
            guard let self else { return }
            self.showChoiceBar("Re-sync all buddies", [("KEEP MY EDITS", { [weak self] in self?.resyncAll(.autoOnly) }), ("INCLUDE MY EDITS", { [weak self] in self?.resyncAll(.everything) })])
        }
    }
    func showChoiceBar(_ title: String, _ options: [(String, () -> Void)]) {
        pendingLeave = nil
        unsavedBar.subviews.forEach { $0.removeFromSuperview() }
        let t = NSTextField(labelWithString: title); t.font = .monospacedSystemFont(ofSize: 11, weight: .heavy); t.textColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1)
        t.frame = NSRect(x: 12, y: 14, width: 150, height: 16); unsavedBar.addSubview(t)
        var x: CGFloat = 170
        for (label, run) in options {
            let w = CGFloat(label.count) * 8 + 24
            let b = PixelButton(title: label); b.frame = NSRect(x: x, y: 8, width: w, height: 28)
            b.onTap = { [weak self] in self?.unsavedBar.isHidden = true; run() }
            unsavedBar.addSubview(b); x += w + 6
        }
        let c = PixelButton(title: "CANCEL"); c.frame = NSRect(x: x, y: 8, width: 72, height: 28); c.onTap = { [weak self] in self?.dismissUnsavedBar() }; unsavedBar.addSubview(c)
        unsavedBar.isHidden = false
        addSubview(unsavedBar, positioned: .above, relativeTo: nil)
        needsLayout = true
    }
    /// Runs the re-sync of every buddy: progress and Stop on the status line, a result with Undo when it ends.
    func resyncAll(_ scope: ResyncScope) {
        guard !app.resyncRunning else { note("Already running"); return }
        attachResync()
        let paths = app.allPackPaths()
        guard !paths.isEmpty else { note("Nothing to sync: no buddy has animations"); return }
        refreshSyncButton()
        app.runResync(paths, scope) { [weak self] r in
            guard let self else { return }
            self.refreshSyncButton(); self.refreshStatusAction()
            if r.done == 0 { self.note(r.cancelled ? "Stopped before any buddy was done" : "Nothing could be measured, so nothing changed"); return }
            let text = r.cancelled ? "Stopped after \(r.done) of \(r.total)" : "Re-synced \(r.done) buddies" + (r.skipped > 0 ? ", \(r.skipped) skipped" : "")
            self.note(text, undo: { [weak self] in
                guard let self else { return }
                let n = self.app.undoResync(); self.note(n > 0 ? "Put back \(n) buddies" : "Nothing to undo")
            })
        }
        refreshStatusAction()
    }
    /// Progress lines of a running re-sync (also one started from Settings) show on the status line with a Stop link.
    func attachResync() {
        app.resyncStatus = { [weak self] msg in
            guard let self, self.app.resyncRunning else { return }
            self.noteTimer?.cancel(); self.typer?.invalidate(); self.typer = nil
            self.toastAction = nil; self.dialogue.text = msg; self.refreshStatusAction(); self.refreshSyncButton()
        }
    }
}
