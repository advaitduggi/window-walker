import AppKit
import ServiceManagement

/// A small box that a section's on/off switch uses to grey out the rows that depend on it.
final class DimGroup {
    var rows: [Dimmable] = []
    func set(on: Bool) { rows.forEach { $0.setDimmed(!on) } }
}

/// Accent colours (Pokémon type colours, as Apple's system colours) for the status dot. The controls all share one tint (Pokéball red).
enum Accent {
    static let red = ToggleControl.ballRed     // fire: Movement, and the tint of every control
    static let indigo = NSColor.systemIndigo   // psychic / night: Bedtime
    static let orange = NSColor.systemOrange   // electric: Reactions
    static let blue = NSColor.systemBlue       // water: Speech Bubbles
    static let teal = NSColor.systemTeal       // ice: Focus Timer
    static let pink = NSColor.systemPink       // fairy: Wardrobe
}

/// Plain words for the numbers, so nobody has to know what "pt/s" is.
enum Words {
    static func speed(_ v: Double) -> String { v < 12 ? "Sleepy" : v < 30 ? "Walking" : v < 60 ? "Jogging" : "Zoomies" }
    static func size(_ v: Double) -> String { v < 24 ? "Tiny" : v < 40 ? "Small" : v < 64 ? "Medium" : v < 100 ? "Big" : "Huge" }
    static func wiggle(_ v: Double) -> String { v < 0.6 ? "Slow-mo" : v < 1.4 ? "Normal" : "Hyper" }
    static func nudge(_ v: Double, _ neg: String, _ pos: String) -> String {
        let n = Int(v.rounded()); return n == 0 ? "Default" : "\(abs(n)) pt \(n < 0 ? neg : pos)"
    }
}

extension AppDelegate {
    /// What the sprite is doing right now, in words (the hero card shows it).
    func statusText() -> String {
        if !enabled { return "Resting in its pokéball" }
        if meeting { return "Hiding in a meeting" }
        switch walker.claude {
        case .working: return "Claude is working…"
        case .waiting: return "Claude needs you!"
        case .done: return "Claude is done!"
        case .none: break
        }
        if let t = walker.buildTool { return "Building with \(t.title)…" }
        if let t = newestTaskText { return t }
        if focusPhase == .focusing { return "Focus: \(focusRemainingText())" }
        if walker.asleep { return focusPhase == .breaking ? "Break: \(focusRemainingText())" : forcedNap ? "Taking a nap" : "Sleeping" }
        if let u = upcoming, u.start > Date() {
            let m = Int((u.start.timeIntervalSinceNow / 60).rounded(.up))
            return "\(u.title) in \(m) min"
        }
        if strainActive, let c = strainCause { return c.status }
        if walker.musicOn { return "Dancing to your music" }
        if offline && reactOffline { return "No internet connection" }
        return walker.wander ? "Strolling around" : "Walking the menu bar"
    }

    /// The coloured dot beside the status line, and whether it pulses.
    func statusDot() -> (NSColor, Bool) {
        if !enabled || meeting { return (.systemGray, false) }
        switch walker.claude {
        case .working: return (Accent.red.blended(withFraction: 0.35, of: .systemOrange) ?? .systemOrange, true)
        case .waiting: return (.systemOrange, true)
        case .done: return (.systemGreen, false)
        case .none: break
        }
        if walker.buildTool != nil { return (.systemPurple, true) }
        if newestTaskText != nil { return (.systemPink, true) }
        if focusPhase == .focusing { return (Accent.teal, true) }
        if walker.asleep { return (Accent.indigo, false) }
        if let u = upcoming, u.start > Date() { return (.systemYellow, true) }
        if walker.musicOn { return (Accent.blue, true) }
        if offline && reactOffline { return (.systemOrange, false) }
        return (.systemGreen, false)
    }
}

/// A short helper line (empty states, tips) between rows.
final class HintRowView: NSView {
    private(set) var label: NSTextField!
    var text: String { get { label.stringValue } set { label.stringValue = newValue } }
    init(text: String, width: CGFloat) {
        let inset: CGFloat = 16
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = Theme.inkSoft
        label.preferredMaxLayoutWidth = width - 2 * inset
        let h = ceil(label.sizeThatFits(NSSize(width: width - 2 * inset, height: .greatestFiniteMagnitude)).height) + 12
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: h))
        autoresizingMask = [.width]
        label.frame = NSRect(x: inset, y: 4, width: width - 2 * inset, height: h - 8)
        addSubview(label)
        self.label = label
    }
    required init?(coder: NSCoder) { fatalError() }
}
