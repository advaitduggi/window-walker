import Foundation
import Darwin

/// A crash leaves one line behind. The app has no crash reporter, so a trap (Swift runtime failure, out-of-range index, force unwrap) used to vanish
/// without a trace. This installs handlers for the fatal signals and for uncaught Objective-C exceptions; each appends the signal, the version and a symbolised backtrace to `~/Library/Logs/WindowWalker-crash.log`, then lets the system carry on with its own handling.
/// Nothing runs while the app is healthy: the file descriptor is opened once at launch and the handlers only call `write` / `backtrace_symbols_fd`.
enum CrashNote {
    private static var fd: Int32 = -1
    private static var header: [CChar] = []
    private static var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 48)

    static func install() {
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs")
        let path = (dir as NSString).appendingPathComponent("WindowWalker-crash.log")
        fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return }
        let v = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"
        header = Array("WindowWalker \(v) died: ".utf8CString)
        for sig in [SIGILL, SIGTRAP, SIGSEGV, SIGBUS, SIGABRT, SIGFPE] {
            signal(sig) { s in
                // No allocation in here: a preallocated header and frame buffer, one static line per signal.
                CrashNote.header.withUnsafeBufferPointer { p in _ = write(CrashNote.fd, p.baseAddress, strlen(p.baseAddress!)) }
                let what: StaticString = s == SIGILL ? "SIGILL (illegal instruction / Swift trap)\n" : s == SIGTRAP ? "SIGTRAP (Swift runtime failure)\n" : s == SIGSEGV ? "SIGSEGV (bad memory access)\n"
                    : s == SIGBUS ? "SIGBUS\n" : s == SIGABRT ? "SIGABRT\n" : "SIGFPE\n"
                _ = write(CrashNote.fd, what.utf8Start, what.utf8CodeUnitCount)
                let count = CrashNote.frames.withUnsafeMutableBufferPointer { p -> Int32 in
                    let n = backtrace(p.baseAddress!, 48); backtrace_symbols_fd(p.baseAddress!, n, CrashNote.fd); return n
                }
                _ = count
                _ = write(CrashNote.fd, "\n", 1)
                signal(s, SIG_DFL); raise(s)
            }
        }
        NSSetUncaughtExceptionHandler { e in
            let text = "WindowWalker uncaught exception: \(e.name.rawValue) \(e.reason ?? "")\n\(e.callStackSymbols.joined(separator: "\n"))\n\n"
            if let d = text.data(using: .utf8) { d.withUnsafeBytes { _ = write(CrashNote.fd, $0.baseAddress, d.count) } }
        }
    }
}
