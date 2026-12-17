import Foundation
import ImageIO

/// Which of a Pokémon's own animations each of its moves plays (stage E6), and when in it the hit lands.
enum MoveAnimator {
    private static let attacking: Set<AnimFamily> = [.melee, .slash, .ranged, .burst, .sound, .setup, .signature]

    /// One animation name per move (nil = no attack animation at all: a plain lunge). The species' own animations go to its strongest moves of its
    /// own type first, one each; the others take the first unused animation that suits the move, then any that suits it, then Attack.
    static func assign(_ moves: [WildMove], types: [String], available: [String]) -> [String?] {
        let pool = available.filter { attacking.contains(AnimFamily.of($0)) }.sorted()
        var out = [String?](repeating: nil, count: moves.count)
        var signatures = pool.filter { AnimFamily.of($0) == .signature }
        for i in moves.indices.sorted(by: { (types.contains(moves[$0].type) ? 1 : 0, moves[$0].power) > (types.contains(moves[$1].type) ? 1 : 0, moves[$1].power) }) where !signatures.isEmpty {
            out[i] = signatures.removeFirst()
        }
        for i in moves.indices where out[i] == nil {
            let fit = AnimFamily.preferred(for: moves[i].intent).flatMap { f in pool.filter { AnimFamily.of($0) == f } }
            out[i] = fit.first { !out.contains($0) } ?? fit.first ?? (pool.contains("Attack") ? "Attack" : pool.first)
        }
        return out
    }

    /// The names that can stand for an attack, for the studio's pickers.
    static func usable(_ names: [String]) -> [String] { names.filter { attacking.contains(AnimFamily.of($0)) }.sorted() }

    struct Timing { var total = 0.6, hit = 0.35, rush = 0.1, back = 0.5 }

    /// Seconds into an animation file at which it rushes, hits and returns (the pack's frame numbers; without them 60 % of its length).
    static func timing(file: String) -> Timing {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil) else { return Timing() }
        let delays = (0..<min(CGImageSourceGetCount(src), 120)).map { i -> Double in
            let p = (CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return max((p?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1, 0.03)
        }
        let total = delays.reduce(0, +)
        guard total > 0 else { return Timing() }
        let meta = PackMeta.entry(forFile: file)
        func at(_ frame: Int?, _ share: Double) -> Double { frame.map { delays.prefix(max(0, min($0, delays.count - 1))).reduce(0, +) } ?? total * share }
        return Timing(total: total, hit: at(meta?.hitFrame, 0.6), rush: at(meta?.rushFrame, 0.2), back: at(meta?.returnFrame, 0.85))
    }
}
