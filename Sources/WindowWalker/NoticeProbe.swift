#if SELFTEST
import AppKit

/// Probe: "noticeprobe <count> <steady|wander|pause>": clicks the ball (panelOpened) on a stratified sample of installed packs and records what
/// the Hop art and the "!" really did on screen. One line per pack in $WW_TEST_DIR/notice.tsv; answers when done.
extension AppDelegate {
    func noticeProbe(_ count: Int, _ mode: String, _ names: [String], done: @escaping (String) -> Void) {
        let all = spriteGroups().first { $0.name == "Pokémon" }?.files.map { $0.path } ?? []
        var picks: [String] = []
        if !names.isEmpty { picks = names.compactMap { n in all.first { $0.hasSuffix("/\(n)/walk.gif") } } }
        else { let step = max(1, all.count / max(count, 1)); picks = stride(from: 0, to: all.count, by: step).prefix(count).map { all[$0] } }
        let out = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["WW_TEST_DIR"] ?? "/tmp") + "/notice-\(mode).tsv")
        var lines = ["pack\tidleMixAtClick\tpausesWanted\tcheerFrames\tcheerDur\tshownMs\tcycles\tinfiniteCheer\tbadgeMs\tbadgeInside\tanims"]
        func next(_ i: Int) {
            guard i < picks.count else { try? lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8); done("\(picks.count) packs -> \(out.path)"); return }
            useSprite(picks[i])
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                if self.walker.wander != (mode == "wander" || mode == "pause") { self.toggleWander() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { click(i, tries: 0) }
            }
        }
        func click(_ i: Int, tries: Int) {
            // "pause": wait (up to 12 s) until the walk stands still; "wander": click at once
            if mode == "pause", tries < 120 {
                let x0 = walker.spriteLayer.presentation()?.position.x ?? 0
                let a = walker.axisLayer?.presentation()?.position.x ?? 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    let x1 = self.walker.spriteLayer.presentation()?.position.x ?? 0
                    let b = self.walker.axisLayer?.presentation()?.position.x ?? 0
                    if abs(x1 - x0) < 0.05, abs(b - a) < 0.05 { sample(i) } else { click(i, tries: tries + 1) }
                }
                return
            }
            sample(i)
        }
        func sample(_ i: Int) {
            let w = walker!
            let name = URL(fileURLWithPath: picks[i]).deletingLastPathComponent().lastPathComponent
            let cheer = w.packLoader?(.cheer)
            let wasMix = w.idleMix
            let start = CACurrentMediaTime()
            var last = -1, cycles = 0, shown = 0.0, badge = 0.0, inside = true, infinite = false, prev = start
            var anims = Set<String>()
            WWLog.write("probe", "click pack=\(name) mode=\(mode) idleMix=\(wasMix)")
            w.handle(.panelOpened)
            if mode == "mood" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { w.verdict(Bubble.heartArt, ok: true) } }
            if mode == "double" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { w.handle(.panelOpened) } }
            func tick() {
                let now = CACurrentMediaTime(), dt = now - prev; prev = now
                if w.artKey == "cheer" {
                    for k in w.spriteLayer.animationKeys() ?? [] {
                        guard let a = w.spriteLayer.animation(forKey: k) as? CAKeyframeAnimation, a.keyPath == "contents" else { continue }
                        anims.insert("\(k.hasPrefix("gesture#") ? "gesture" : k):\(a.repeatCount.isInfinite ? "inf" : String(Int(a.repeatCount)))\(w.idleMix ? "+mix" : "")")
                        if a.repeatCount.isInfinite { infinite = true }
                    }
                    if let c = w.spriteLayer.presentation()?.contents {
                        if let n = w.sprite.frames.firstIndex(where: { $0 === (c as AnyObject) }) {
                            shown += dt
                            if last < 0 { cycles = 1 } else if n < last { cycles += 1 }
                            last = n
                        }
                    }
                }
                if let b = w.badge, b.superlayer != nil, (b.presentation()?.opacity ?? 0) > 0.5 {
                    badge += dt
                    let root = w.stageLayer
                    if let p = b.superlayer?.presentation() {
                        let r = p.convert(b.presentation()?.frame ?? b.frame, to: root!)
                        if r.maxY > root!.bounds.maxY + 0.5 || r.minY < -0.5 { inside = false }
                    }
                }
                if now - start < 6 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { tick() } ; return }
                lines.append("\(name)\t\(wasMix)\t\(mode)\t\(cheer?.frames.count ?? 0)\t\(String(format: "%.2f", cheer?.delays.reduce(0, +) ?? 0))\t\(Int(shown * 1000))\t\(cycles)\t\(infinite)\t\(Int(badge * 1000))\t\(inside)\t\(anims.sorted().joined(separator: ","))")
                next(i + 1)
            }
            tick()
        }
        next(0)
    }
}
#endif
