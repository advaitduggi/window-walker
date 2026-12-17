import AppKit

/// The wild encounter's look, after the old handheld games: a 5x7 pixel font and the tuft of tall grass the wild Pokémon stands in.

/// A 5x7 pixel font for the encounter box (capitals only, like the games).
enum PixelText {
    private static let glyphs: [Character: [UInt8]] = [   // seven rows of five bits, top first
        "A": [14, 17, 17, 31, 17, 17, 17], "B": [30, 17, 17, 30, 17, 17, 30], "C": [14, 17, 16, 16, 16, 17, 14], "D": [30, 17, 17, 17, 17, 17, 30],
        "E": [31, 16, 16, 30, 16, 16, 31], "F": [31, 16, 16, 30, 16, 16, 16], "G": [14, 17, 16, 23, 17, 17, 15], "H": [17, 17, 17, 31, 17, 17, 17],
        "I": [14, 4, 4, 4, 4, 4, 14], "J": [7, 2, 2, 2, 2, 18, 12], "K": [17, 18, 20, 24, 20, 18, 17], "L": [16, 16, 16, 16, 16, 16, 31],
        "M": [17, 27, 21, 21, 17, 17, 17], "N": [17, 25, 25, 21, 19, 19, 17], "O": [14, 17, 17, 17, 17, 17, 14], "P": [30, 17, 17, 30, 16, 16, 16],
        "Q": [14, 17, 17, 17, 21, 18, 13], "R": [30, 17, 17, 30, 20, 18, 17], "S": [15, 16, 16, 14, 1, 1, 30], "T": [31, 4, 4, 4, 4, 4, 4],
        "U": [17, 17, 17, 17, 17, 17, 14], "V": [17, 17, 17, 17, 17, 10, 4], "W": [17, 17, 17, 21, 21, 21, 10], "X": [17, 17, 10, 4, 10, 17, 17],
        "Y": [17, 17, 10, 4, 4, 4, 4], "Z": [31, 1, 2, 4, 8, 16, 31],
        "0": [14, 17, 19, 21, 25, 17, 14], "1": [4, 12, 4, 4, 4, 4, 14], "2": [14, 17, 1, 2, 4, 8, 31], "3": [30, 1, 1, 14, 1, 1, 30],
        "4": [2, 6, 10, 18, 31, 2, 2], "5": [31, 16, 30, 1, 1, 17, 14], "6": [6, 8, 16, 30, 17, 17, 14], "7": [31, 1, 2, 4, 8, 8, 8],
        "8": [14, 17, 17, 14, 17, 17, 14], "9": [14, 17, 17, 15, 1, 2, 12],
        "!": [4, 4, 4, 4, 4, 0, 4], "?": [14, 17, 1, 2, 4, 0, 4], ".": [0, 0, 0, 0, 0, 0, 4], "-": [0, 0, 0, 31, 0, 0, 0], "'": [4, 4, 8, 0, 0, 0, 0],
        ":": [0, 4, 0, 0, 0, 4, 0], "/": [1, 1, 2, 4, 8, 16, 16], "%": [24, 25, 2, 4, 8, 19, 3], "+": [0, 4, 4, 31, 4, 4, 0], " ": [0, 0, 0, 0, 0, 0, 0], "♀": [14, 17, 14, 4, 14, 4, 0], "♂": [7, 3, 13, 18, 18, 12, 0], "✦": [4, 4, 14, 31, 14, 4, 4],
        "▶": [8, 12, 14, 15, 14, 12, 8],
    ]

    /// Capitals without accents, so every species name can be drawn ("Flabébé" -> "FLABEBE").
    static func clean(_ s: String) -> String {
        String(s.replacingOccurrences(of: "’", with: "'").folding(options: .diacriticInsensitive, locale: nil).uppercased().filter { glyphs[$0] != nil })
    }

    static func width(_ s: String, _ px: CGFloat) -> CGFloat { s.isEmpty ? 0 : CGFloat(clean(s).count) * 6 * px - px }

    /// Draws with its lower left corner at `p` (unflipped), `px` points per font pixel.
    static func draw(_ s: String, at p: NSPoint, px: CGFloat, color: NSColor, shadow: NSColor? = nil) {
        var x = p.x
        for ch in clean(s) {
            if let rows = glyphs[ch] {
                for (r, bits) in rows.enumerated() {
                    for c in 0..<5 where bits & (16 >> c) != 0 {
                        let sq = NSRect(x: x + CGFloat(c) * px, y: p.y + CGFloat(6 - r) * px, width: px, height: px)
                        if let shadow { shadow.setFill(); sq.offsetBy(dx: px / 2, dy: -px / 2).fill() }
                        color.setFill(); sq.fill()
                    }
                }
            }
            x += 6 * px
        }
    }
}

/// The tuft of tall grass the wild Pokémon stands in.
enum WildSpot {
    private static func grass(width: CGFloat) -> CGImage? {
        // One blade cluster, 8 x 5 pixels: dark blades, lighter middles.
        let art = ["..d....d", ".dld..dl", ".dld.dld", "dlldddll", "dddddddd"]
        let px: CGFloat = 1, tile = 8 * px, n = max(2, Int((width / tile).rounded(.up)))
        let img = NSImage(size: NSSize(width: CGFloat(n) * tile, height: 5 * px), flipped: false) { _ in
            for t in 0..<n {
                for (r, row) in art.enumerated() {
                    for (c, ch) in row.enumerated() where ch != "." {
                        (ch == "d" ? NSColor(srgbRed: 0.13, green: 0.50, blue: 0.24, alpha: 1) : NSColor(srgbRed: 0.40, green: 0.76, blue: 0.32, alpha: 1)).setFill()
                        NSRect(x: CGFloat(t) * tile + CGFloat(c) * px, y: CGFloat(4 - r) * px, width: px, height: px).fill()
                    }
                }
            }
            return true
        }
        return img.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Dresses `tuft` as a patch of grass `width` wide, anchored at its centre.
    static func grass(in tuft: CALayer, width: CGFloat) {
        tuft.contents = grass(width: width)
        tuft.contentsGravity = .bottom
        tuft.magnificationFilter = .nearest
        tuft.contentsScale = 1
        tuft.bounds = CGRect(x: 0, y: 0, width: width, height: 5)
        tuft.masksToBounds = true
    }
}
