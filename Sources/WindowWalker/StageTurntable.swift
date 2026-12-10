import AppKit

/// StageView, split by area (pure move from SettingsWindow.swift). Members that were `private` are internal here so the extensions can share them.
extension StageView {
    static func dialBarColor(bright: Bool) -> CGColor { (bright ? ToggleControl.ballRed.blended(withFraction: 0.08, of: .white) ?? ToggleControl.ballRed : ToggleControl.ballRed).cgColor }
    static func dialScale(_ v: CGFloat) -> CATransform3D { CATransform3DMakeScale(v, v, 1) }
    /// One of eight pixel chevrons (6 x 9 pt in the pointing direction, cream with an ink outline), drawn pre-rotated into a small bitmap, no antialiasing.
    static func chevronImage(_ dir: Int) -> CGImage? {
        let px = 18, ink = CGColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1), cream = CGColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setShouldAntialias(false); ctx.setLineCap(.square); ctx.setLineJoin(.miter)
        ctx.translateBy(x: CGFloat(px) / 2, y: CGFloat(px) / 2); ctx.rotate(by: -CGFloat(dir) * .pi / 4)   // screen angles run down, the bitmap's up
        let path = CGMutablePath(); path.move(to: CGPoint(x: -4, y: 8)); path.addLine(to: CGPoint(x: 4, y: 0)); path.addLine(to: CGPoint(x: -4, y: -8))
        ctx.addPath(path); ctx.setStrokeColor(ink); ctx.setLineWidth(6); ctx.strokePath()
        ctx.addPath(path); ctx.setStrokeColor(cream); ctx.setLineWidth(3); ctx.strokePath()
        return ctx.makeImage()
    }
    var dialLearned: Bool { stored(UserDefaults.standard.object(forKey: "dialLearned"), 0...1, 0) >= 1 }
    var dialGeometry: (c: CGPoint, rx: CGFloat, ry: CGFloat) {
        let w = arena.bounds.width, pw = w * Self.diskFrac, ph = pw * 0.30
        return (CGPoint(x: w / 2, y: floorY), pw / 2 * 0.95, ph / 2 * 0.95)
    }
    func dialPoint(_ r: Int) -> CGPoint {
        let g = dialGeometry, v = Self.dialVectors[r]
        return CGPoint(x: g.c.x + v.0 * g.rx, y: g.c.y + v.1 * g.ry)
    }

    /// (Re)builds the ring, a tick at every direction this animation has art for, and the knob on the one it faces.
    func installDial() {
        dialLayer.sublayers = nil
        dialLayer.removeFromSuperlayer()
        dialLayer.frame = arena.bounds
        let g = dialGeometry
        let track = CAShapeLayer()
        track.path = CGPath(ellipseIn: CGRect(x: g.c.x - g.rx, y: g.c.y - g.ry, width: g.rx * 2, height: g.ry * 2), transform: nil)
        track.fillColor = nil; track.strokeColor = NSColor(srgbRed: 0.28, green: 0.38, blue: 0.22, alpha: ringHover || handleHover ? 0.9 : 0.55).cgColor
        track.lineWidth = 3; track.lineDashPattern = [3, 5]; track.lineCap = .square
        dialLayer.addSublayer(track); dialTrack = track
        // Direction of travel, drawn on the platform: a thin red arrow for forwards, a thin white needle opposite for backwards.
        let east = !Self.walksWest(facing)   // the left-hand directions walk west
        let sgn: CGFloat = east ? 1 : -1, ly = g.c.y, reach = g.rx * 0.86   // on the disk's own left-right axis, near the two points of the rim
        let fwd = CAShapeLayer(), fp = CGMutablePath()   // the forward arrow: the same slim solid point as the needle, in red
        fp.move(to: CGPoint(x: g.c.x + sgn * reach, y: ly)); fp.addLine(to: CGPoint(x: g.c.x + sgn * (reach - 14), y: ly - 3)); fp.addLine(to: CGPoint(x: g.c.x + sgn * (reach - 14), y: ly + 3)); fp.closeSubpath()
        fwd.path = fp; fwd.fillColor = ToggleControl.ballRed.cgColor
        dialLayer.addSublayer(fwd)
        let tip = CAShapeLayer(), tp = CGMutablePath()   // the needle: a slim white point
        tp.move(to: CGPoint(x: g.c.x - sgn * reach, y: ly)); tp.addLine(to: CGPoint(x: g.c.x - sgn * (reach - 14), y: ly - 3)); tp.addLine(to: CGPoint(x: g.c.x - sgn * (reach - 14), y: ly + 3)); tp.closeSubpath()
        tip.path = tp; tip.fillColor = NSColor.white.withAlphaComponent(0.95).cgColor
        dialLayer.addSublayer(tip)
        // Until the handle has been dragged once, FORWARD / BACK are written beside the two points.
        dialCaptions = []
        if !dialLearned {
            for (word, side) in [("FORWARD", sgn), ("BACK", -sgn)] as [(String, CGFloat)] {
                let t = CATextLayer(); t.string = word; t.fontSize = 7; t.font = NSFont.monospacedSystemFont(ofSize: 7, weight: .heavy); t.contentsScale = 2; t.alignmentMode = .center
                t.foregroundColor = NSColor.white.cgColor; t.shadowColor = NSColor.black.cgColor; t.shadowOpacity = 0.6; t.shadowRadius = 1; t.shadowOffset = .zero
                t.frame = CGRect(x: g.c.x + side * (reach - 7) - 25, y: ly + 7, width: 50, height: 9)
                dialLayer.addSublayer(t); dialCaptions.append(t)
            }
        }
        let shown = dialAvail.contains(facing) ? facing : 2   // an angle this animation lacks is drawn side-on, so the handle rests there
        let ink = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 1).cgColor
        dialTicks = [:]
        for r in dialAvail.sorted() where r != shown {   // the other stops: small dots, clearly not buttons
            let t = CALayer(); t.bounds = CGRect(x: 0, y: 0, width: 6, height: 6); t.position = dialPoint(r); t.cornerRadius = 3
            t.backgroundColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
            t.borderWidth = 1.5; t.borderColor = ink; t.opacity = dialDragging ? 1 : 0.6
            dialLayer.addSublayer(t); dialTicks[r] = t
        }
        // The handle: the size slider's thumb: a cream chamfered box (22 x 14, 2 pt ink rim) with a thin red bar across the middle. Never rotated.
        dialKnob.bounds = CGRect(x: 0, y: 0, width: 22, height: 14)
        dialKnob.contents = nil
        dialKnob.sublayers = nil
        dialKnob.shadowOpacity = 0
        func chamfer(_ r: CGRect, _ c: CGFloat) -> CGPath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: r.minX + c, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c)); p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c)); p.addLine(to: CGPoint(x: r.minX, y: r.minY + c)); p.closeSubpath()
            return p
        }
        let body = CAShapeLayer(); body.path = chamfer(dialKnob.bounds.insetBy(dx: 1, dy: 1), 3)
        body.fillColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor
        body.strokeColor = ink; body.lineWidth = 2; body.lineJoin = .miter
        dialKnob.addSublayer(body)
        let bar = CALayer(); bar.frame = CGRect(x: 4, y: 6, width: 14, height: 2)
        bar.backgroundColor = Self.dialBarColor(bright: handleHover || dialDragging)
        dialKnob.addSublayer(bar); dialBar = bar
        dialKnob.position = dialPoint(shown)
        dialKnob.transform = Self.dialScale(dialDragging ? 1.1 : handleHover ? 1.08 : 1)
        dialLayer.addSublayer(dialKnob)
        // Chevrons hugging the thumb, along the ring's tangent there, drawn as pre-rendered pixel sprites of the nearest of eight directions (no rotated layers).
        dialChevrons = []
        let fv = Self.dialVectors[shown]
        if dialAvail.count > 1 {
            let kp = dialKnob.position
            var tx = g.rx * fv.1, ty = -g.ry * fv.0
            let len = max(hypot(tx, ty), 0.001); tx /= len; ty /= len
            let edge = min(abs(tx) > 0.001 ? 11 / abs(tx) : .infinity, abs(ty) > 0.001 ? 7 / abs(ty) : .infinity)   // centre to the box edge along the tangent
            for side in [-1, 1] as [CGFloat] {
                let dx = side * tx, dy = side * ty
                let dir = (Int((atan2(dy, dx) / (.pi / 4)).rounded()) + 8) % 8
                let c = CALayer(); c.bounds = CGRect(x: 0, y: 0, width: 9, height: 9)
                let reach = edge + 3 + 4
                c.position = CGPoint(x: kp.x + dx * reach, y: kp.y + dy * reach)
                c.contents = Self.chevronImage(dir); c.contentsScale = 2; c.magnificationFilter = .nearest; c.minificationFilter = .nearest
                dialLayer.addSublayer(c); dialChevrons.append((c, .zero))
            }
            applyChevronState()
        }
        let kp = dialKnob.position
        dialAX.setAccessibilityParent(self); dialAX.setAccessibilityFrameInParentSpace(NSRect(x: kp.x - 11, y: kp.y - 7 + topH, width: 22, height: 14))
        dialAX.valueText = { [weak self] in "Facing " + (self?.facingName.lowercased() ?? "") }
        dialAX.step = { [weak self] d in self?.stepDial(d) }
        window?.invalidateCursorRects(for: self)
        dialLayer.isHidden = tab != 0
        if canvas.superlayer === arena { arena.insertSublayer(dialLayer, below: canvas) } else { arena.addSublayer(dialLayer) }   // the whole ring sits behind the buddy
    }

    /// The direction the pointer is nearest to on the ring, among the ones this animation has art for.
    func dialRow(at p: CGPoint) -> Int? {
        let g = dialGeometry
        let nx = (p.x - g.c.x) / g.rx, ny = (p.y - g.c.y) / g.ry
        guard hypot(nx, ny) > 0.35 else { return nil }
        let a = atan2(ny, nx)
        func gap(_ r: Int) -> CGFloat { let v = Self.dialVectors[r]; var d = abs(atan2(v.1, v.0) - a); if d > .pi { d = 2 * .pi - d }; return d }
        return dialAvail.min { gap($0) < gap($1) }
    }

    func dialHit(_ p: CGPoint) -> Bool {
        guard tab == 0 else { return false }   // the turntable belongs to the Buddy tab
        let g = dialGeometry, r = hypot((p.x - g.c.x) / g.rx, (p.y - g.c.y) / g.ry)
        return r > 0.55 && r < 1.45
    }

    func dialMove(to p: CGPoint) {
        guard let r = dialRow(at: p) else { return }
        setDialRow(r)
    }
    func setDialRow(_ r: Int) {
        guard r != facing else { return }
        facing = r; facingChanged = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)   // a click under the finger at every stop
        let from = dialKnob.position
        show(key, message: nil)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = CABasicAnimation(keyPath: "position"); slide.fromValue = NSValue(point: from); slide.toValue = NSValue(point: dialKnob.position)
            slide.duration = 0.1; slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dialKnob.add(slide, forKey: "slide")
        }
        if dialDragging { showDialChip() }
        NSAccessibility.post(element: dialAX, notification: .valueChanged)
    }
    /// Left / Right with the handle focused: the previous / next direction this animation has art for.
    func stepDial(_ d: Int) {
        let order = dialAvail.sorted(); guard order.count > 1 else { return }
        let cur = dialAvail.contains(facing) ? facing : 2
        guard let i = order.firstIndex(of: cur) else { return }
        pushLookUndo("dial"); setDialRow(order[(i + d + order.count) % order.count])
    }
    /// Only the handle turns the buddy: its place, widened by 8 pt.
    func handleHit(_ p: CGPoint) -> Bool {
        guard tab == 0, !editing, !priEditing, !dialLayer.isHidden else { return false }
        return CGRect(x: dialKnob.position.x - 19, y: dialKnob.position.y - 15, width: 38, height: 30).contains(p)   // the 22 x 14 thumb, 8 pt wider each way
    }
    /// A click on the ring or a tick does not turn anything: the handle gives a small nudge along the ring and the status line says how it works.
    func nudgeHandle() {
        note("Drag the handle to turn the buddy")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fv = Self.dialVectors[dialAvail.contains(facing) ? facing : 2], g = dialGeometry
        var tx = g.rx * fv.1, ty = -g.ry * fv.0; let len = max(hypot(tx, ty), 0.001); tx = tx / len * 2; ty = ty / len * 2
        let a = CAKeyframeAnimation(keyPath: "position"); a.isAdditive = true
        a.values = [NSValue(point: .zero), NSValue(point: CGPoint(x: tx, y: ty)), NSValue(point: CGPoint(x: -tx, y: -ty)), NSValue(point: .zero)]
        a.keyTimes = [0, 0.3, 0.7, 1]; a.duration = 0.25
        dialKnob.add(a, forKey: "nudge")
    }
    var facingName: String { facingLabel.stringValue.replacingOccurrences(of: " · SIDE ONLY", with: "") }
    /// The chevrons breathe (opacity and a 2 pt push outward, one `CABasicAnimation` each, no per-frame code) only until the handle has been dragged once
    /// and while the pointer is over the ring; otherwise they rest at 45%. Reduce Motion: still, 70%.
    func applyChevronState() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (l, _) in dialChevrons {
            l.removeAnimation(forKey: "pulse")
            if reduce { l.opacity = 0.8 }
            else if !dialLearned || ringHover || handleHover || dialDragging {
                l.opacity = 1
                let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 0.45; o.toValue = 1
                o.duration = 1.2; o.autoreverses = true; o.repeatCount = .infinity; o.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.add(o, forKey: "pulse")
            } else { l.opacity = 0.55 }
        }
    }
    func applyDialHover() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dialTrack?.strokeColor = NSColor(srgbRed: 0.28, green: 0.38, blue: 0.22, alpha: ringHover || handleHover || dialDragging ? 0.9 : 0.55).cgColor
        dialKnob.transform = Self.dialScale(dialDragging ? 1.1 : handleHover ? 1.08 : 1)
        dialBar?.backgroundColor = Self.dialBarColor(bright: handleHover || dialDragging)
        CATransaction.commit()
        applyChevronState()
    }
    /// The direction's name beside the handle while it is dragged (inside the canvas width, never over the metrics margin).
    func showDialChip() {
        if dialChip.superlayer !== arena {
            dialChip.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.95).cgColor; dialChip.cornerRadius = 4
            dialChipText.fontSize = 8; dialChipText.font = NSFont.monospacedSystemFont(ofSize: 8, weight: .heavy); dialChipText.contentsScale = 2
            dialChipText.foregroundColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1).cgColor; dialChipText.alignmentMode = .center
            dialChip.addSublayer(dialChipText); arena.addSublayer(dialChip)
        }
        let name = facingName, w = CGFloat(name.count) * 5.4 + 14
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dialChip.bounds = CGRect(x: 0, y: 0, width: w, height: 14)
        dialChipText.string = name; dialChipText.frame = CGRect(x: 0, y: 2, width: w, height: 11)
        let p = dialKnob.position
        dialChip.position = CGPoint(x: min(max(p.x, w / 2 + 4), canvas.frame.maxX - w / 2), y: p.y - 28)
        dialChip.isHidden = false
        CATransaction.commit()
    }
    func hideDialChip() { dialChip.isHidden = true; dialTicks.values.forEach { $0.opacity = 0.6 } }
    /// Right-click help for the ring and its handle.
    func ringHelp(at windowPoint: NSPoint) -> String? {
        let p = convert(windowPoint, from: nil), ap = CGPoint(x: p.x, y: p.y - topH)
        guard tab == 0, !editing, !priEditing, !dialLayer.isHidden, handleHit(ap) || dialHit(ap) else { return nil }
        return Tips.dialRing
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        guard tab == 0, !editing, !priEditing, !dialDragging else { return }
        let p = arenaPoint(event), h = handleHit(p), r = h || dialHit(p)
        if h != handleHover || r != ringHover { handleHover = h; ringHover = r; applyDialHover() }
    }
    override func mouseExited(with event: NSEvent) {
        if handleHover || ringHover { handleHover = false; ringHover = false; applyDialHover() }
    }
    override func accessibilityChildren() -> [Any]? {
        var c = super.accessibilityChildren() ?? []
        if tab == 0, !editing, !priEditing { c.append(dialAX) }
        return c
    }

    /// With the window guide on, the canvas clips the picture to the bar's height but never at its left and right edge: a wide animation overflows into the
    /// margin of the stage (the brackets and the size bar are drawn above it), so the viewer's edges never cut the buddy.
    func updateCanvasMask() {
        canvas.masksToBounds = false
        if showBar {
            let m = canvas.mask ?? CALayer()
            m.backgroundColor = NSColor.white.cgColor
            m.frame = CGRect(x: -1200, y: 0, width: canvas.bounds.width + 2400, height: canvas.bounds.height)
            canvas.mask = m
        } else { canvas.mask = nil }
    }

    /// Shows or hides the menu bar canvas: with it the picture is clipped to the bar exactly as on screen; without it the buddy stands free
    /// (same scale). The guide fades in and out.
    func applyBar(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.25 : 0)
        if !animated { CATransaction.setDisableActions(true) }
        updateCanvasMask()
        canvas.backgroundColor = NSColor(white: 0.08, alpha: showBar ? 0.38 : 0).cgColor
        frameLine.opacity = showBar ? 1 : 0
        barTag.opacity = showBar ? 1 : 0
        barEdge?.opacity = showBar ? 1 : 0
        rebuildGuides(); guideLayer.opacity = showBar ? 1 : 0   // the gap / overlap brackets follow the window guide, with the same fade
        CATransaction.commit()
    }
}
