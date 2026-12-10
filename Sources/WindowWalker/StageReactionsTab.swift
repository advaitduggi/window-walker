import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    // MARK: Edit priority

    func priorityRows() -> [String: PriorityStack.Row] {
        func imgs(_ n: String) -> [CGImage] { Bubble.named(n).map { [$0.frame, $0.glyph].compactMap { $0 } } ?? [] }
        return [
            "claude": .init(key: "claude", title: "Claude Code", caption: "spark bubble while it works", images: imgs("spark"), symbol: nil),
            "build": .init(key: "build", title: "Builds", caption: "hammer while a build runs", images: [], symbol: "hammer.fill"),
            "focus": .init(key: "focus", title: "Focus timer", caption: "hourglass while you focus", images: imgs("hourglass"), symbol: nil),
            "music": .init(key: "music", title: "Music", caption: "notes while a song plays", images: imgs("note"), symbol: nil),
        ]
    }

    func enterPriority() {
        if moveMode { exitMove() }
        guard !editing, !priEditing else { return }
        priOriginal = Walker.savedPriority(); priOrder = priOriginal
        priEditing = true
        let keep: [NSView] = [prevBuddy, nameLabel, saveButton, priStack, priReset, dialogue]
        priHiddenViews = subviews.filter { v in !v.isHidden && !keep.contains(where: { $0 === v }) }
        priHiddenViews.forEach { $0.isHidden = true }
        priHiddenLayers = [canvas, frameLine, dialLayer, guideLayer, spriteLayer, bubbleLayer].filter { !$0.isHidden }
        priHiddenLayers.forEach { $0.isHidden = true }
        priStack.rows = priorityRows(); priStack.order = priOrder.map { $0.rawValue }
        [priStack, priReset].forEach { $0.isHidden = false }
        say(priNote.stringValue)
        prevBuddy.tip = Tips.backPriority
        prevBuddy.onTap = { [weak self] in self?.leavePriority() }
        prevBuddy.setAccessibilityLabel("Back"); prevBuddy.isHidden = false
        nameLabel.tip = nil
        nameLabel.stringValue = "PRIORITY"
        refreshSave(); needsLayout = true
    }

    func leavePriority() {
        guard priEditing else { return }
        if priOrder != priOriginal {
            let a = NSAlert()
            a.messageText = "Save your changes to the priority?"
            a.informativeText = "The order of the reactions was changed and not saved yet."
            a.addButton(withTitle: "Save"); a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: app.setReactionPriority(priOrder); priOriginal = priOrder; note("Priority saved")
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        closePriority()
    }

    func closePriority() {
        priEditing = false
        [priStack, priReset].forEach { $0.isHidden = true }
        priHiddenViews.forEach { $0.isHidden = false }; priHiddenViews = []
        priHiddenLayers.forEach { $0.isHidden = false }; priHiddenLayers = []
        prevBuddy.tip = Tips.prevBuddy
        prevBuddy.onTap = { [weak self] in self?.step(-1) }
        prevBuddy.setAccessibilityLabel("Previous Pokémon"); prevBuddy.isHidden = true
        nameLabel.stringValue = buddyName
        nameLabel.tip = Credits.artTip(for: path)
        setTab(tab)
        refreshSave(); needsLayout = true
    }
}
