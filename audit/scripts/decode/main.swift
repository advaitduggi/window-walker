// Decode-cost + alpha/fringe probe. Compiled together with the app's REAL Config.swift and Sprite.swift (read-only use).
// usage: decode <gif> <heightPt> <scale>
import AppKit
import ImageIO
import Darwin

func footprintMB() -> Double {
    var info = task_vm_info_data_t(); var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}
func peakMB() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_maxrss) / 1_048_576 }

let a = CommandLine.arguments
guard a.count >= 4, let h = Double(a[2]), let sc = Double(a[3]) else { print("usage"); exit(2) }
let base = footprintMB()
let t0 = Date()
guard let sp = loadSprite(path: a[1], scale: CGFloat(sc), height: CGFloat(h)) else { print("RESULT path=\(a[1]) loadSprite=nil (graceful) peakRSS=\(String(format: "%.0f", peakMB()))MB t=\(String(format: "%.2f", Date().timeIntervalSince(t0)))s"); exit(0) }
let dt = Date().timeIntervalSince(t0)
let after = footprintMB()
var decoded = 0
for f in sp.frames { decoded += f.bytesPerRow * f.height }
// alpha / fringe statistics over all frames
var semi = 0.0, opaque = 0.0, total = 0.0, edgeLumSum = 0.0, edgeN = 0.0, ghost = [Double]()
for f in sp.frames {
    let w = f.width, hh = f.height
    guard let ctx = CGContext(data: nil, width: w, height: hh, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    ctx.draw(f, in: CGRect(x: 0, y: 0, width: w, height: hh))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var op = 0.0
    for i in 0..<(w * hh) {
        let al = Double(p[i*4+3]); total += 1
        if al == 255 { opaque += 1; op += 1 }
        else if al > 0 { semi += 1
            let r = Double(p[i*4]) / al * 255, g = Double(p[i*4+1]) / al * 255, b = Double(p[i*4+2]) / al * 255
            edgeLumSum += 0.2126*r + 0.7152*g + 0.0722*b; edgeN += 1 }
    }
    ghost.append(op / Double(w * hh))
}
let gmin = ghost.min() ?? 0, gmax = ghost.max() ?? 0
let dmin = sp.delays.min() ?? 0, dmax = sp.delays.max() ?? 0
print(String(format: "RESULT %@ | %dx%d px/frame frames=%d decoded=%.1fMB footprintΔ=%.1fMB peakRSS=%.0fMB t=%.2fs | delays %.0f-%.0fms | semiAlpha=%.1f%% of px, mean edge luma=%.0f/255 | opaque%%/frame min=%.1f max=%.1f",
    (a[1] as NSString).lastPathComponent, sp.frames[0].width, sp.frames[0].height, sp.frames.count, Double(decoded)/1_048_576, after - base, peakMB(), dt, dmin*1000, dmax*1000,
    100*semi/max(total,1), edgeN > 0 ? edgeLumSum/edgeN : -1, 100*gmin, 100*gmax))
