import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    var bubbleScopeText: String { bubbleAll ? "Bubble: all animations" : "Bubble: \(animTitle(key)) only" }
    func animTitle(_ k: String) -> String { k.hasPrefix("x:") ? String(k.dropFirst(2)) : (Self.moodNames[k] ?? k) }
    func toggleBubbleAll() {
        bubbleAll.toggle(); UserDefaults.standard.set(bubbleAll, forKey: "bubbleAll")
        syncBase = draftLook   // switching the scope is not an edit
        refreshBubbleChrome(); say(bubbleScopeText)
    }
    /// The Bubble tab's small readouts: the shown animation (a dot while its bubble has unsaved edits), Default / Custom, the scope switch.
    func refreshBubbleChrome() {
        // The name plate carries the animation on the Bubble tab (just its name), a dot while its bubble has unsaved edits (anyEdit: the edit is still in the draft).
        if !editing, !priEditing {
            if tab == 1 { nameLabel.stringValue = animTitle(key) + (dirtyLooks.contains(key) || anyEdit ? " •" : ""); nameLabel.tip = Tips.bubblePlate }
            else { nameLabel.stringValue = buddyName; nameLabel.tip = Credits.artTip(for: path) }
        }
        let d = draftLook, custom = d.bx != 0 || d.by != 0 || abs(d.bs - 1) > 0.001 || d.flip
        bubbleState.stringValue = custom ? "Custom" : "Default"
        bubbleState.textColor = custom ? NSColor(srgbRed: 0.45, green: 0.90, blue: 0.92, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.85)
        allChip.isOn = bubbleAll; allChip.setAccessibilityValue(bubbleAll ? "on" : "off")
    }

    @objc func scaleMoved(_ sender: NSSlider) { applyScale(CGFloat((sender.doubleValue * 10).rounded() / 10)) }
    func applyScale(_ v: CGFloat) {
        pushLookUndo("bscale")
        bubbleScale = v; scaleChanged = true; refreshSave()
        scaleSlider.doubleValue = Double(v); scaleValue.stringValue = String(format: "%.1f×", Double(v))
        let side = 16 * Self.bubbleK * v
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bubbleLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        for l in bubbleLayer.sublayers ?? [] { l.bounds = bubbleLayer.bounds; l.position = CGPoint(x: side / 2, y: side / 2) }
        placeBubble()
        CATransaction.commit()
    }

    func buildSymbols() {
        let items = Self.symbolNames.compactMap { n -> (title: String, key: String, image: CGImage?)? in
            guard let a = Bubble.named(n) else { return nil }
            let side = 16
            guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            for img in [a.frame, a.glyph] { ctx.draw(img, in: CGRect(x: 0, y: 0, width: side, height: side)) }
            return (n, n, ctx.makeImage())
        }
        symStrip.set(items, current: symbol)
    }
    func stepSymbol(_ d: Int) {
        let all = Self.symbolNames.filter { Bubble.named($0) != nil }
        guard let i = all.firstIndex(of: symbol) else { return }
        pickSymbol(all[(i + d + all.count) % all.count])
    }
    func pickSymbol(_ n: String) {
        symbol = n; symStrip.select(n)
        CATransaction.begin(); CATransaction.setDisableActions(true); applyBubbleLook(); fit(); CATransaction.commit()
    }
}
