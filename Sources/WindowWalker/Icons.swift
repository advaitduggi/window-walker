import AppKit

/// What the menu bar pokeball shows: full colour while the sprite is out, greyed out when it is home or the app is off ("an
/// empty ball"), and full colour with a "z" while it sleeps.
enum BallState { case home, out, asleep }

/// Pokeball drawn in code (macOS has no pokeball emoji). Scales from the 18 pt menu bar size
/// down to the small "selected" marker in the sprite rows.
func pokeballIcon(side: CGFloat = 18, state: BallState = .out) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
        guard let logo = (state == .home ? BallLogo.grey : BallLogo.color) else { return true }
        let k = side / 18
        NSGraphicsContext.current?.cgContext.interpolationQuality = .none   // crisp pixel art
        NSGraphicsContext.current?.cgContext.draw(logo, in: r.insetBy(dx: 0.5 * k, dy: 0.5 * k))
        if state == .asleep {   // a little "z" on the lid
            let ink = NSColor(white: 0.12, alpha: 1)
            let z = NSAttributedString(string: "z", attributes: [
                .font: NSFont.boldSystemFont(ofSize: 9 * k), .foregroundColor: NSColor.white,
                .strokeColor: ink, .strokeWidth: -4])
            z.draw(at: NSPoint(x: r.maxX - 8.5 * k, y: r.maxY - 11.5 * k))
        }
        return true
    }
    img.isTemplate = false
    img.accessibilityDescription = state == .asleep ? "Pokéball, sleeping" : "Pokéball"
    return img
}
