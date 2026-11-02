import CoreGraphics
import Foundation

/// Pixel-art speech bubbles, stored as character grids and turned into tiny images once (no image files).
/// `#` outline, `.` fill, `r` red, `b` blue, space transparent. Show them with nearest-neighbour magnification.
enum Bubble {
    /// Exclamation bubble, 16x16 px.
    static let exclaim = [
        "  ############  ",
        " #............# ",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#..............#",
        "#......rr......#",
        "#......rr......#",
        "#......rr......#",
        "#..............#",
        " #............# ",
        "  #####..#####  ",
        "      #.#       ",
        "      ##        ",
    ]

    /// "…" bubble (three dots), 16x16 px.
    static let dots = [
        "  ############  ",
        " #............# ",
        "#..............#",
        "#..............#",
        "#..............#",
        "#..............#",
        "#...##.##.##...#",
        "#...##.##.##...#",
        "#..............#",
        "#..............#",
        "#..............#",
        "#..............#",
        " #............# ",
        "  #####..#####  ",
        "      #.#       ",
        "      ##        ",
    ]

    /// "?" bubble (blue), 16x16 px.
    static let question = [
        "  ############  ",
        " #............# ",
        "#.....bbbb.....#",
        "#....bb..bb....#",
        "#........bb....#",
        "#.......bb.....#",
        "#......bb......#",
        "#......bb......#",
        "#..............#",
        "#......bb......#",
        "#......bb......#",
        "#..............#",
        " #............# ",
        "  #####..#####  ",
        "      #.#       ",
        "      ##        ",
    ]

    static let exclaimImage = image(exclaim)
    static let dotsImage = image(dots)
    static let questionImage = image(question)

    static func image(_ rows: [String]) -> CGImage? {
        let h = rows.count, w = rows.map(\.count).max() ?? 0
        guard w > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                let rgb: (UInt8, UInt8, UInt8)
                switch ch {
                case "#": rgb = (16, 16, 16)
                case ".": rgb = (255, 255, 255)
                case "r": rgb = (213, 48, 31)
                case "b": rgb = (55, 98, 144)
                default: continue
                }
                let i = (y * w + x) * 4
                bytes[i] = rgb.0; bytes[i + 1] = rgb.1; bytes[i + 2] = rgb.2; bytes[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
