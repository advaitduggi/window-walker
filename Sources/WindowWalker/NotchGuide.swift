import AppKit

/// Temporary glowing overlay that shows the portal zone around the notch while tuning Notch padding.
/// Sits above everything (including Alcove's window) and is click-through.
final class NotchGuide {
    private let window: NSWindow
    private let zone = CALayer()
    private let notch = CAShapeLayer()
    private let leftLabel = CATextLayer(), rightLabel = CATextLayer()
    private var pendingHide: DispatchWorkItem?

    private let margin: CGFloat = 30      // room for the glow
    private let labelBand: CGFloat = 22   // room under the bar for the labels

    init() {
        window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: 2147483630)   // above Alcove (2147483629)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        let view = NSView()
        view.wantsLayer = true
        window.contentView = view
        let glow = NSColor(red: 0.2, green: 0.9, blue: 1, alpha: 1).cgColor

        zone.backgroundColor = NSColor(red: 0.2, green: 0.9, blue: 1, alpha: 0.18).cgColor
        zone.borderColor = glow
        zone.borderWidth = 1.5
        zone.cornerRadius = 8
        zone.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]   // rounded at the bottom
        zone.shadowColor = glow
        zone.shadowOpacity = 1
        zone.shadowRadius = 10
        zone.shadowOffset = .zero
        view.layer?.addSublayer(zone)

        notch.fillColor = nil
        notch.strokeColor = NSColor(white: 1, alpha: 0.85).cgColor
        notch.lineWidth = 1
        notch.lineDashPattern = [4, 3]
        view.layer?.addSublayer(notch)

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        for l in [leftLabel, rightLabel] {
            l.fontSize = 11
            l.foregroundColor = NSColor.white.cgColor
            l.alignmentMode = .center
            l.contentsScale = scale
            view.layer?.addSublayer(l)
        }
    }

    /// `hardware` is the notch's x-range in screen coordinates; `padding` is the extra per side.
    func show(hardware: ClosedRange<CGFloat>, padding: CGFloat, screen: NSScreen) {
        pendingHide?.cancel()
        let barH = screen.safeAreaInsets.top
        let notchW = hardware.upperBound - hardware.lowerBound
        let zoneW = notchW + 2 * padding
        let frame = NSRect(x: screen.frame.minX + hardware.lowerBound - padding - margin,
                           y: screen.frame.maxY - barH - labelBand,
                           width: zoneW + 2 * margin, height: barH + labelBand)
        window.setFrame(frame, display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        zone.frame = CGRect(x: margin, y: labelBand, width: zoneW, height: barH)
        let notchRect = CGRect(x: margin + padding, y: labelBand, width: notchW, height: barH)
        notch.path = CGPath(roundedRect: notchRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        let text = "+\(Int(padding)) pt"
        for (l, x) in [(leftLabel, margin - 20), (rightLabel, margin + zoneW - 20)] {
            l.string = text
            l.frame = CGRect(x: x, y: 2, width: 40, height: 15)
        }
        CATransaction.commit()

        if !window.isVisible {
            window.alphaValue = 0
            window.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; window.animator().alphaValue = 1 }
    }

    /// Fades out after `delay` seconds unless `show` is called again.
    func hide(after delay: TimeInterval) {
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; self.window.animator().alphaValue = 0 },
                                                 completionHandler: { if self.window.alphaValue == 0 { self.window.orderOut(nil) } })
        }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
