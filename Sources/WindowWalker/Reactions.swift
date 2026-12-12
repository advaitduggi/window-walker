import AppKit
import IOKit.ps

/// Charger and battery, as the sprite sees them.
struct PowerInfo: Equatable {
    var hasBattery = false
    var plugged = false
    var charging = false
    var percent = 100
}

/// Things happening on the Mac that the sprite reacts to: Spotify / Music playing, the charger and battery level, the
/// screen locking. Every source is an event (distributed notification or a run-loop source), so nothing polls, and each
/// can be switched off from the menu (`configure`).
final class Reactions {
    var onMusic: ((Bool) -> Void)?
    var onTrack: ((String) -> Void)?   // Spotify's current track id ("spotify:track:..."), whenever it reports playing
    var onPower: ((PowerInfo, _ initial: Bool) -> Void)?
    var onLock: ((Bool) -> Void)?

    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var powerSource: CFRunLoopSource?
    private var lastPower: PowerInfo?
    private var playing = Set<String>()   // players that last reported "Playing"

    private static let players: [(name: String, id: String)] = [
        ("com.spotify.client.PlaybackStateChanged", "com.spotify.client"),
        ("com.apple.Music.playerInfo", "com.apple.Music"),
        ("com.apple.iTunes.playerInfo", "com.apple.Music"),
    ]

    /// Installs exactly the observers whose switches are on (and removes the rest).
    func configure(music: Bool, battery: Bool, lock: Bool) {
        removeObservers()
        if !music, reportedOn { endMusicNow() }
        let dc = DistributedNotificationCenter.default()
        if music {
            for p in Reactions.players {
                add(dc, p.name) { [weak self] n in
                    let state = (n.userInfo?["Player State"] as? String)?.lowercased()
                    self?.setPlaying(state == "playing", id: p.id)
                    if state == "playing", let track = Reactions.trackIdentity(n.userInfo) { self?.onTrack?(track) }
                }
            }
            // A player that quits while playing never says "stopped".
            add(NSWorkspace.shared.notificationCenter, NSWorkspace.didTerminateApplicationNotification.rawValue) { [weak self] n in
                if let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier {
                    self?.setPlaying(false, id: id, immediate: true)
                }
            }
        }
        if lock {
            add(dc, "com.apple.screenIsLocked") { [weak self] _ in self?.onLock?(true) }
            add(dc, "com.apple.screenIsUnlocked") { [weak self] _ in self?.onLock?(false) }
        }
        if battery { startPower() }
    }

    /// Everything off (the app is disabled): no observers, and any music effect ends.
    func stop() {
        removeObservers()
        if reportedOn { endMusicNow() }
    }

    private func removeObservers() {
        for t in tokens { t.center.removeObserver(t.token) }
        tokens = []
        if let src = powerSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            CFRunLoopSourceInvalidate(src)
        }
        powerSource = nil
        lastPower = nil
    }

    #if SELFTEST
    /// The self-test copy listens to prefixed names, so the real Spotify / lock traffic on this Mac cannot disturb a test run.
    private static let testPrefix = ProcessInfo.processInfo.environment["WW_NAME_PREFIX"] ?? ""
    #else
    private static let testPrefix = ""
    #endif

    private func add(_ center: NotificationCenter, _ name: String, _ handler: @escaping (Notification) -> Void) {
        let n = center is DistributedNotificationCenter ? Reactions.testPrefix + name : name
        tokens.append((center, center.addObserver(forName: Notification.Name(n), object: nil, queue: .main, using: handler)))
    }

    private var reportedOn = false          // what `onMusic` was last told
    private var offWork: DispatchWorkItem?  // a pause / stop is only reported after 1.2 s: Spotify posts Paused then Playing around a skip, and each flip rebuilt the walk

    private func endMusicNow() {
        offWork?.cancel(); offWork = nil
        playing = []
        if reportedOn { reportedOn = false; onMusic?(false) }
    }

    private func setPlaying(_ on: Bool, id: String, immediate: Bool = false) {
        if on {
            playing.insert(id)
            offWork?.cancel(); offWork = nil
            if !reportedOn { reportedOn = true; onMusic?(true) }
            return
        }
        playing.remove(id)
        guard playing.isEmpty, reportedOn else { return }
        if immediate { endMusicNow(); return }
        offWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.playing.isEmpty else { return }
            self.endMusicNow()
        }
        offWork = w
        DispatchQueue.main.asyncAfter(owner: "Reactions.setPlaying", deadline: .now() + 1.2, execute: w)   // one-shot
    }

    /// A stable identity for "the song that is playing": Spotify's track id, else Music's persistent id, else name | artist | length.
    static func trackIdentity(_ info: [AnyHashable: Any]?) -> String? {
        guard let info else { return nil }
        if let t = info["Track ID"] as? String, !t.isEmpty { return t }
        for k in ["PersistentID", "Persistent ID"] {
            if let v = info[k] { return "pid:\(v)" }
        }
        let name = info["Name"] as? String ?? "", artist = info["Artist"] as? String ?? "", total = info["Total Time"].map { "\($0)" } ?? ""
        return name.isEmpty && artist.isEmpty ? nil : "\(name)|\(artist)|\(total)"
    }

    // MARK: Power

    private func startPower() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<Reactions>.fromOpaque(ctx).takeUnretainedValue().powerChanged(initial: false)
        }, ctx)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        powerSource = src
        powerChanged(initial: true)
    }

    private func powerChanged(initial: Bool) {
        let info = Reactions.readPower()
        guard info.hasBattery, info != lastPower else { return }
        lastPower = info
        onPower?(info, initial)
    }

    static func readPower() -> PowerInfo {
        var info = PowerInfo()
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return info }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            info.hasBattery = true
            info.plugged = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            info.charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
            let cap = d[kIOPSCurrentCapacityKey] as? Int ?? 100, full = d[kIOPSMaxCapacityKey] as? Int ?? 100
            info.percent = full > 0 ? cap * 100 / full : cap
        }
        return info
    }
}
