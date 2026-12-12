import Foundation

/// `asyncAfter` that names its owner. Identical to the plain call in a release build; under SELFTEST it logs when the one-shot fires.
extension DispatchQueue {
    func asyncAfter(owner: String, deadline: DispatchTime, execute work: @escaping @convention(block) () -> Void) {
        #if SELFTEST
        asyncAfter(deadline: deadline) { WWLog.write("after", "owner=\(owner)"); work(); WWLog.checkBubbles() }
        #else
        asyncAfter(deadline: deadline, execute: work)
        #endif
    }
    func asyncAfter(owner: String, deadline: DispatchTime, execute item: DispatchWorkItem) {
        #if SELFTEST
        asyncAfter(deadline: deadline) {
            guard !item.isCancelled else { return }
            WWLog.write("after", "owner=\(owner)"); item.perform(); WWLog.checkBubbles()
        }
        #else
        asyncAfter(deadline: deadline, execute: item)
        #endif
    }
}

#if SELFTEST
/// Debug-only state log (never compiled into the shipped app). One line per event: `HH:mm:ss.SSS tag key=value`.
/// Written to `$WW_STATE_LOG`, else `$WW_TEST_DIR/state.log`; silent when neither is set.
enum WWLog {
    private static let url: URL? = {
        let env = ProcessInfo.processInfo.environment
        if let p = env["WW_STATE_LOG"] { return URL(fileURLWithPath: p) }
        if let d = env["WW_TEST_DIR"] { return URL(fileURLWithPath: d).appendingPathComponent("state.log") }
        return nil
    }()
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()
    private static var handle: FileHandle? = {
        guard let u = url else { return nil }
        if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: u); _ = try? h?.seekToEnd(); return h
    }()

    static var snapshot: (() -> String)?
    private static var lastSnap = ""
    /// Logs the live bubble layers when they differ from the last line written.
    static func checkBubbles() {
        checkPresence()
        let s = snapshot?() ?? ""
        if s != lastSnap { lastSnap = s; write("bubbles", s.isEmpty ? "none" : s) }
    }

    static func write(_ tag: String, _ kv: @autoclosure () -> String) {
        guard let h = handle else { return }
        h.write(Data("\(fmt.string(from: Date())) \(tag) \(kv())\n".utf8))
    }

    private static func show(_ v: Any) -> String {
        let m = Mirror(reflecting: v)
        if m.displayStyle == .optional { return m.children.isEmpty ? "nil" : "set" }
        if v is DispatchWorkItem { return "set" }
        return String(String(describing: v).prefix(40))
    }

    /// A lifecycle flag or token changed (called from a SELFTEST-only didSet).
    static func flag<T>(_ name: String, _ old: T, _ new: T) {
        let o = show(old), n = show(new)
        if o != n { write("flag", "\(name)=\(o)->\(n)"); checkBubbles() }
    }
}
#endif
