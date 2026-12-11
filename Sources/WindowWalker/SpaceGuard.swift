import AppKit

/// Which kind of Space is the primary display showing? A normal desktop, or a fullscreen / Split View Space.
///
/// PRIVATE API: the window server's own `SLS` calls (older name `CGS`), resolved at run time with `dlsym`, never linked. The app is an accessory app shipped
/// outside the App Store. Every symbol may be missing on some macOS version: then `primaryIsNormalDesktop()` returns nil and the caller falls back to
/// window geometry. This is the only file that touches these calls. (The geometry alone cannot tell a fullscreen Space from a maximized window on a
/// notched Mac, and `NSWindow.isOnActiveSpace` is useless here because the overlay is on every Space.)
enum SpaceGuard {
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias DisplaySpaceFn = @convention(c) (Int32, CFString) -> UInt64
    private typealias ActiveSpaceFn = @convention(c) (Int32) -> UInt64
    private typealias SpaceTypeFn = @convention(c) (Int32, UInt64) -> Int32

    private struct Symbols { let conn: ConnFn; let displaySpace: DisplaySpaceFn?; let active: ActiveSpaceFn?; let type: SpaceTypeFn; let name: String }

    private static func find<T>(_ names: [String], as: T.Type) -> (T, String)? {
        for n in names { if let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), n) { return (unsafeBitCast(p, to: T.self), n) } }   // RTLD_DEFAULT
        return nil
    }

    private static let symbols: Symbols? = {
        guard let (conn, cn) = find(["SLSMainConnectionID", "CGSMainConnectionID"], as: ConnFn.self),
              let (type, _) = find(["SLSSpaceGetType", "CGSSpaceGetType"], as: SpaceTypeFn.self) else { return nil }
        let ds = find(["SLSManagedDisplayGetCurrentSpace", "CGSManagedDisplayGetCurrentSpace"], as: DisplaySpaceFn.self)?.0
        let ac = find(["SLSGetActiveSpace", "CGSGetActiveSpace"], as: ActiveSpaceFn.self)?.0
        guard ds != nil || ac != nil else { return nil }
        return Symbols(conn: conn, displaySpace: ds, active: ac, type: type, name: cn.hasPrefix("SLS") ? "SLS" : "CGS")
    }()

    static var sourceName: String { symbols?.name ?? "none" }
    /// The last raw Space type read (for the log).
    private(set) static var lastType: Int32 = -1

    private static var primaryUUID: CFString? {
        guard let u = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID())?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u)
    }

    /// true = a normal desktop (type 0), false = anything else (fullscreen 4, system 2, Split View...), nil = cannot tell.
    static func primaryIsNormalDesktop() -> Bool? {
        guard let s = symbols else { return nil }
        let conn = s.conn()
        var space: UInt64 = 0
        if let f = s.displaySpace, let uuid = primaryUUID { space = f(conn, uuid) }
        if space == 0, let f = s.active { space = f(conn) }
        guard space != 0 else { return nil }
        let t = s.type(conn, space)
        lastType = t
        guard t >= 0 else { return nil }
        return t == 0
    }
}

/// Hidden diagnostic: `defaults write local.windowwalker spaceLog -bool YES` appends one line per hide / show decision to ~/Library/Logs/WindowWalker-spaces.log.
enum SpaceLog {
    static var on: Bool { UserDefaults.standard.bool(forKey: "spaceLog") }

    static func write(show: Bool, why: String, screen: NSScreen, bar: CGFloat, cover: String, visible: Bool) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        let line = "\(f.string(from: Date())) | \(show ? "show" : "hide") by \(why) | \(SpaceGuard.sourceName) type=\(SpaceGuard.lastType) | bar=\(bar) | inset=\(screen.safeAreaInsets.top) | frame=\(screen.frame) | visibleFrame=\(screen.visibleFrame) | cover=\(cover) | windowVisible=\(visible)\n"
        let dir = NSHomeDirectory() + "/Library/Logs"
        let path = dir + "/WindowWalker-spaces.log"
        guard let data = line.data(using: .utf8) else { return }
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: URL(fileURLWithPath: path)) }
    }
}
