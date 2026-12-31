import QuartzCore

/// Times the parts of the tray's build under SELFTEST (`benchpanel` prints them); free in the shipped app.
enum BuildLap {
    #if SELFTEST
    static var t0 = 0.0, last = 0.0
    static var laps: [String] = []
    static func start() { t0 = CACurrentMediaTime(); last = t0; laps = [] }
    static func lap(_ name: String) { let n = CACurrentMediaTime(); laps.append(String(format: "%@=%.1f", name, (n - last) * 1000)); last = n }
    #else
    @inline(__always) static func start() {}
    @inline(__always) static func lap(_ name: String) {}
    #endif
}
