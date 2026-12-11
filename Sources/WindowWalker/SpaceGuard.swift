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

/// Membership of the overlay window in Spaces (private `SLS` calls, same rules as `SpaceGuard`: resolved with `dlsym`, nil / false when missing).
/// With `.canJoinAllSpaces` the window is on a fullscreen app's Space too, and is drawn there for the moment between the swipe and macOS announcing the
/// switch (a flash), and again missing for a moment on the way back. Instead the window belongs to the normal desktops of the primary display only:
/// the window server then never draws it on a fullscreen Space, with nothing for the app to do and nothing to undo on return.
enum SpaceMembership {
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias CopySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias MoveFn = @convention(c) (Int32, CFArray, CFArray) -> Void

    private static func find<T>(_ names: [String], as: T.Type) -> T? {
        for n in names { if let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), n) { return unsafeBitCast(p, to: T.self) } }
        return nil
    }
    private static let conn = find(["SLSMainConnectionID", "CGSMainConnectionID"], as: ConnFn.self)
    private static let copySpaces = find(["SLSCopyManagedDisplaySpaces", "CGSCopyManagedDisplaySpaces"], as: CopySpacesFn.self)
    private static let addTo = find(["SLSAddWindowsToSpaces", "CGSAddWindowsToSpaces"], as: MoveFn.self)
    private typealias WindowSpacesFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private static let spacesForWindows = find(["SLSCopySpacesForWindows", "CGSCopySpacesForWindows"], as: WindowSpacesFn.self)
    private static let removeFrom = find(["SLSRemoveWindowsFromSpaces", "CGSRemoveWindowsFromSpaces"], as: MoveFn.self)

    static var available: Bool { conn != nil && copySpaces != nil && addTo != nil && removeFrom != nil && spacesForWindows != nil }
    /// What the last call did (for the log).
    private(set) static var lastSummary = "not run"

    /// (normal desktop ids, every other space id) of the primary display; nil when it cannot be read.
    static func primarySpaces() -> (normal: [UInt64], other: [UInt64])? {
        guard let conn, let copySpaces, let arr = copySpaces(conn())?.takeRetainedValue() as? [[String: Any]], !arr.isEmpty else { return nil }
        var uuid: String?
        if let u = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID())?.takeRetainedValue(), let str = CFUUIDCreateString(nil, u) { uuid = (str as String).uppercased() }
        let display = arr.first { ($0["Display Identifier"] as? String)?.uppercased() == uuid } ?? (arr.count == 1 ? arr[0] : arr.first { ($0["Display Identifier"] as? String) == "Main" })
        guard let spaces = display?["Spaces"] as? [[String: Any]] else { return nil }
        var normal: [UInt64] = [], other: [UInt64] = []
        for sp in spaces {
            guard let id = (sp["id64"] as? NSNumber)?.uint64Value ?? (sp["ManagedSpaceID"] as? NSNumber)?.uint64Value else { continue }
            if (sp["type"] as? NSNumber)?.intValue == 0 { normal.append(id) } else { other.append(id) }
        }
        return normal.isEmpty ? nil : (normal, other)
    }

    /// Put the window on the normal desktops and take it off every fullscreen / other Space. Returns false (and changes nothing) when the calls are
    /// missing or the list cannot be read: the caller then keeps `.canJoinAllSpaces`.
    @discardableResult
    static func confine(windowNumber: Int) -> Bool {
        guard windowNumber > 0, available, let conn, let addTo, let removeFrom, let sp = primarySpaces() else { lastSummary = "unavailable"; return false }
        let win = [NSNumber(value: windowNumber)] as CFArray
        let c = conn()
        addTo(c, win, sp.normal.map { NSNumber(value: $0) } as CFArray)
        if !sp.other.isEmpty { removeFrom(c, win, sp.other.map { NSNumber(value: $0) } as CFArray) }
        // Verify: a window that ended up on NO Space would never show again, so anything but "on every normal desktop" counts as failure.
        guard let spacesForWindows, let got = spacesForWindows(c, 7, win)?.takeRetainedValue() as? [NSNumber] else { lastSummary = "verify unreadable"; return false }
        let have = Set(got.map { $0.uint64Value })
        guard Set(sp.normal).isSubset(of: have), have.isDisjoint(with: sp.other) else { lastSummary = "verify failed have=\(have.count)"; return false }
        lastSummary = "normal=\(sp.normal.count) removedFrom=\(sp.other.count)"
        return true
    }
}

/// Hidden diagnostic: `defaults write local.windowwalker spaceLog -bool YES` appends one line per hide / show decision to ~/Library/Logs/WindowWalker-spaces.log.
enum SpaceLog {
    static var on: Bool { UserDefaults.standard.bool(forKey: "spaceLog") }

    static func note(_ text: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        append("\(f.string(from: Date())) | \(text)\n")
    }

    private static func append(_ line: String) {
        let path = NSHomeDirectory() + "/Library/Logs/WindowWalker-spaces.log"
        guard let data = line.data(using: .utf8) else { return }
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: URL(fileURLWithPath: path)) }
    }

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
