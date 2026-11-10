import AppKit
import CoreAudio
import DiskArbitration

/// What the sprite notices about the Mac itself. Every source is an event (a CoreAudio listener, workspace notifications, a
/// dispatch memory-pressure source, a file-system event stream), nothing polls. Like Presence, the system-wide listeners are
/// registered once and their callbacks are coalesced, so a burst (a Bluetooth device flapping) becomes one diff, never a loop.
enum VolumeEvent { case mounted, ejected, pulled }
enum MemoryLevel: Int { case normal, warning, critical }

final class Awareness {
    var onAudio: ((_ name: String, _ connected: Bool) -> Void)?
    var onVolume: ((VolumeEvent, _ name: String) -> Void)?
    var onDisplay: ((_ connected: Bool) -> Void)?
    var onThermal: ((_ state: ProcessInfo.ThermalState, _ initial: Bool) -> Void)?
    var onMemory: ((_ level: MemoryLevel) -> Void)?
    var onLowPower: ((_ on: Bool, _ initial: Bool) -> Void)?
    var onScreenshot: (() -> Void)?
    var onDownload: (() -> Void)?
    var onDiskLow: ((_ freeGB: Double) -> Void)?

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var audioListener: AudioObjectPropertyListenerBlock?
    private var audioKnown: [String: String] = [:]      // uid -> name of the Bluetooth outputs seen last
    private var audioEmitted: [String: Date] = [:]
    private var audioPending = false
    private var screens = NSScreen.screens.count
    private var displayPending = false
    private var memorySource: DispatchSourceMemoryPressure?
    private var volumes: [String: String] = [:]         // mount path -> name of the external drives we know
    private var unmounting = Set<String>()              // paths the system announced it was about to unmount (a proper eject)
    private var shotStream: FSEventStreamRef?
    private var shotSeen: [String] = []
    private var dlStream: FSEventStreamRef?
    private var dlPartialAt = Date.distantPast          // when a browser's half-finished file (.crdownload, .download, .part) was last seen
    private var dlLast = Date.distantPast
    private var dlDir = ""
    private var lastDiskWarn = Date.distantPast

    /// Installs exactly the observers whose switches are on (and removes the rest).
    func configure(audio: Bool, drives: Bool, displays: Bool, strain: Bool, lowPower: Bool, screenshots: Bool, downloads: Bool = false, disk: Bool = false) {
        stop()
        let ws = NSWorkspace.shared.notificationCenter
        if audio { startAudio() }
        if drives {
            for v in mountedExternals() { volumes[v.path] = v.name }
            add(ws, NSWorkspace.didMountNotification) { [weak self] n in self?.mounted(n) }
            add(ws, NSWorkspace.willUnmountNotification) { [weak self] n in if let p = Awareness.path(n) { self?.unmounting.insert(p) } }
            add(ws, NSWorkspace.didUnmountNotification) { [weak self] n in self?.unmounted(n) }
        }
        if displays {
            screens = NSScreen.screens.count
            add(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in self?.scheduleDisplays() }
        }
        if strain {
            add(.default, ProcessInfo.thermalStateDidChangeNotification) { [weak self] _ in
                self.map { $0.onThermal?(ProcessInfo.processInfo.thermalState, false) } }
            onThermal?(ProcessInfo.processInfo.thermalState, true)
            let src = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
            src.setEventHandler { [weak self, weak src] in
                guard let d = src?.data else { return }
                self?.onMemory?(d.contains(.critical) ? .critical : d.contains(.warning) ? .warning : .normal)
            }
            src.resume()
            memorySource = src
        }
        if lowPower {
            add(.default, Notification.Name.NSProcessInfoPowerStateDidChange) { [weak self] _ in
                self.map { $0.onLowPower?(ProcessInfo.processInfo.isLowPowerModeEnabled, false) } }
            onLowPower?(ProcessInfo.processInfo.isLowPowerModeEnabled, true)
        }
        if screenshots { startScreenshots() }
        if downloads { startDownloads() }
        if disk {
            add(ws, NSWorkspace.didWakeNotification) { [weak self] _ in self?.checkDisk() }
            add(ws, NSWorkspace.didMountNotification) { [weak self] _ in self?.checkDisk() }
            checkDisk()
        }
    }

    // MARK: Disk space

    /// Free space on the startup disk, checked at launch, after sleep and when a drive is mounted (never polled). Under 5 GB asks for
    /// help; at most one warning every six hours.
    static let diskLowBytes: Int64 = 5_000_000_000
    func checkDisk() {
        guard Date().timeIntervalSince(lastDiskWarn) > 6 * 3600 else { return }
        let url = URL(fileURLWithPath: "/")
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = v?.volumeAvailableCapacityForImportantUsage, free < Awareness.diskLowBytes else { return }
        lastDiskWarn = Date()
        onDiskLow?(Double(free) / 1e9)
    }

    // MARK: Downloads

    /// Watches ~/Downloads for a finished download. Browsers write `name.crdownload` / `name.download` / `name.part` and rename it
    /// when done, so a file that appears right after such a partial file counts; plain files that just show up (an unzipped folder,
    /// a copy) stay quiet. Only top-level names are looked at, no file is ever read. The folder asks for access the first time.
    private func startDownloads() {
        var dir = NSHomeDirectory() + "/Downloads"
        #if SELFTEST
        if let d = ProcessInfo.processInfo.environment["WW_DOWNLOADS_DIR"] { dir = d }
        #endif
        dlDir = dir
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<Awareness>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            for i in 0..<count where flags[i] & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed) != 0 {
                me.sawDownload(list[i], inside: me.dlDir)
            }
        }
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [dir] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        dlStream = s
    }

    private func sawDownload(_ path: String, inside dir: String) {
        let url = URL(fileURLWithPath: path)
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path == URL(fileURLWithPath: dir).resolvingSymlinksInPath().path else { return }
        let name = url.lastPathComponent, ext = url.pathExtension.lowercased()
        guard !name.hasPrefix(".") else { return }
        if ["crdownload", "download", "part", "partial", "opdownload"].contains(ext) { dlPartialAt = Date(); return }
        guard FileManager.default.fileExists(atPath: path),
              Date().timeIntervalSince(dlPartialAt) < 900,
              Date().timeIntervalSince(dlLast) > 3 else { return }
        dlLast = Date()
        dlPartialAt = .distantPast
        onDownload?()
    }

    func stop() {
        for t in tokens { t.0.removeObserver(t.1) }
        tokens = []
        if let l = audioListener {
            var a = Awareness.devicesAddress()
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, DispatchQueue.main, l)
        }
        audioListener = nil
        audioKnown = [:]
        memorySource?.cancel(); memorySource = nil
        volumes = [:]; unmounting = []
        if let s = shotStream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        shotStream = nil
        if let s = dlStream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        dlStream = nil
    }

    private func add(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping (Notification) -> Void) {
        tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: handler)))
    }

    // MARK: Headphones (Bluetooth audio devices)

    private static func devicesAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func startAudio() {
        audioKnown = Awareness.bluetoothOutputs()
        var a = Awareness.devicesAddress()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleAudio() }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, DispatchQueue.main, block) == noErr { audioListener = block }
    }

    private func scheduleAudio() {
        guard !audioPending else { return }
        audioPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in   // a connecting device announces itself a few times
            guard let self else { return }
            self.audioPending = false
            guard self.audioListener != nil else { return }
            let now = Awareness.bluetoothOutputs()
            let quiet = { (uid: String) -> Bool in Date().timeIntervalSince(self.audioEmitted[uid] ?? .distantPast) > 3 }   // flapping gets one bubble
            for (uid, name) in now where self.audioKnown[uid] == nil && quiet(uid) { self.audioEmitted[uid] = Date(); self.onAudio?(name, true) }
            for (uid, name) in self.audioKnown where now[uid] == nil && quiet(uid) { self.audioEmitted[uid] = Date(); self.onAudio?(name, false) }
            self.audioKnown = now
        }
    }

    /// uid -> name of every Bluetooth device that can play sound (AirPods, speakers, headsets).
    static func bluetoothOutputs() -> [String: String] {
        var a = devicesAddress()
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr, size > 0 else { return [:] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [:] }
        var out: [String: String] = [:]
        for id in ids {
            var t = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var transport: UInt32 = 0, ts = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &t, 0, nil, &ts, &transport) == noErr,
                  transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE else { continue }
            var s = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var streams: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &s, 0, nil, &streams) == noErr, streams > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID) else { continue }
            out[uid] = string(id, kAudioObjectPropertyName) ?? "Headphones"
        }
        return out
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &cf) == noErr, let v = cf else { return nil }
        return v.takeRetainedValue() as String
    }

    // MARK: Drives

    private static func path(_ n: Notification) -> String? { (n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path }

    /// A USB stick, SD card or external disk: local, removable or ejectable, not internal and not a mounted disk image (.dmg).
    private func external(_ url: URL) -> String? {
        guard let v = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeNameKey]),
              v.volumeIsLocal == true, v.volumeIsInternal != true, v.volumeIsEjectable == true || v.volumeIsRemovable == true else { return nil }
        if let session = DASessionCreate(nil), let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL),
           let d = DADiskCopyDescription(disk) as? [String: Any], (d[kDADiskDescriptionDeviceProtocolKey as String] as? String) == "Disk Image" { return nil }
        return v.volumeName ?? url.lastPathComponent
    }

    private func mountedExternals() -> [(path: String, name: String)] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .compactMap { u in external(u).map { (u.path, $0) } }
    }

    private func mounted(_ n: Notification) {
        guard let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL, let name = external(url) else { return }
        volumes[url.path] = name
        onVolume?(.mounted, name)
    }

    private func unmounted(_ n: Notification) {
        guard let p = Awareness.path(n), let name = volumes.removeValue(forKey: p) else { return }
        // No "about to unmount" first means it was yanked out (Finder's Eject and the system's own unmounts announce themselves).
        onVolume?(unmounting.remove(p) != nil ? .ejected : .pulled, name)
    }

    // MARK: Displays

    private func scheduleDisplays() {
        guard !displayPending else { return }
        displayPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in   // a plug-in sends a burst of parameter changes
            guard let self else { return }
            self.displayPending = false
            let now = NSScreen.screens.count
            if now != self.screens { let connected = now > self.screens; self.screens = now; self.onDisplay?(connected) }
        }
    }

    // MARK: Screenshots

    /// Watches the screenshot folder (the system's setting, else the Desktop) for a new "Screenshot …" / "Screen Shot …" picture.
    /// Matching by name keeps it from reading any file, so it needs no extra permission beyond what the folder already asks.
    private func startScreenshots() {
        var dir = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location").map { ($0 as NSString).expandingTildeInPath } ?? NSHomeDirectory() + "/Desktop"
        #if SELFTEST
        if let d = ProcessInfo.processInfo.environment["WW_SCREENSHOT_DIR"] { dir = d }
        #endif
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<Awareness>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            for i in 0..<count where flags[i] & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed) != 0 {
                me.sawFile(list[i])
            }
        }
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [dir] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        shotStream = s
    }

    private func sawFile(_ path: String) {
        let name = (path as NSString).lastPathComponent
        let ext = (path as NSString).pathExtension.lowercased()
        guard !name.hasPrefix("."), ["png", "jpg", "jpeg", "heic", "tiff", "gif"].contains(ext),
              name.hasPrefix("Screenshot") || name.hasPrefix("Screen Shot"), !shotSeen.contains(path) else { return }
        shotSeen = Array((shotSeen + [path]).suffix(20))
        onScreenshot?()
    }
}

// MARK: App side

/// How each Mac event is shown. One-shots use a tier (urgent: a drive yanked out, critical heat or memory; normal: headphones, drives,
/// displays; quiet: screenshots, Low Power Mode). Heat, memory and Low Power are also *ambient*: no bubble, the sprite just walks slower.
extension AppDelegate {
    func configureAwareness() {
        awareness.onAudio = { [weak self] _, on in self?.walker.emote(Bubble.awareness(on ? .headphones : .headphonesOff), duration: 2) }
        awareness.onVolume = { [weak self] event, _ in
            switch event {
            case .mounted: self?.walker.emote(Bubble.awareness(.drive), duration: 2)
            case .ejected: self?.walker.emote(Bubble.awareness(.driveEject), duration: 1.5, tier: .quiet)
            case .pulled: self?.walker.emote(Bubble.awareness(.drivePulled), duration: 4, tier: .urgent)   // "Disk Not Ejected Properly"
            }
        }
        awareness.onDisplay = { [weak self] on in self?.walker.emote(Bubble.awareness(on ? .display : .displayOff), duration: 2) }
        awareness.onThermal = { [weak self] state, initial in self?.thermalChanged(state, initial: initial) }
        awareness.onMemory = { [weak self] level in self?.memoryChanged(level) }
        awareness.onLowPower = { [weak self] on, initial in
            guard let self else { return }
            self.lowPower = on
            self.updateAmbient()
            if !initial { self.walker.emote(Bubble.awareness(.lowPower), duration: 1.5, tier: .quiet) }
        }
        awareness.onDownload = { [weak self] in self?.walker.emote(Bubble.awareness(.downloaded), duration: 2) }
        awareness.onDiskLow = { [weak self] _ in self?.walker.emote(Bubble.awareness(.diskLow), duration: 4, tier: .urgent) }
        awareness.onScreenshot = { [weak self] in self?.walker.emote(Bubble.awareness(.camera), duration: 1.2, tier: .quiet) }
        guard enabled else { awareness.stop(); return }
        awareness.configure(audio: reactAudio, drives: reactDrives, displays: reactDisplays, strain: reactStrain, lowPower: reactLowPower, screenshots: reactScreenshot, downloads: reactDownloads, disk: reactDisk)
        if !reactStrain { strain = (.nominal, .normal) }
        if !reactLowPower { lowPower = false }
        updateAmbient()
    }

    func thermalChanged(_ state: ProcessInfo.ThermalState, initial: Bool) {
        strain.thermal = state
        updateAmbient()
        if state == .critical, !initial, cooledDown(&lastStrainBubble) { walker.emote(Bubble.awareness(.hot), duration: 3, tier: .urgent) }
    }

    func memoryChanged(_ level: MemoryLevel) {
        strain.memory = level
        updateAmbient()
        if level == .critical, cooledDown(&lastStrainBubble) { walker.emote(Bubble.awareness(.memory), duration: 3, tier: .urgent) }
    }

    /// One warning a half-minute at most, so a machine that hovers at the edge does not nag.
    private func cooledDown(_ last: inout Date) -> Bool {
        guard Date().timeIntervalSince(last) > 30 else { return false }
        last = Date()
        return true
    }

    /// The sprite's slowdown and look from everything that is going on at once. Speeds multiply, with a floor.
    func updateAmbient() {
        var speed: CGFloat = 1
        var look = AmbientLook.none
        if reactStrain {
            if strain.thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue { look = .hot; speed *= 0.7 }
            if strain.memory != .normal { if look == .none { look = .strained }; speed *= 0.8 }
        }
        if reactLowPower && lowPower { speed *= 0.85 }
        walker.setAmbient(look: look, speed: max(speed, 0.35))
        refresh()
    }

    func setAwareness(_ key: String, _ on: Bool) {
        switch key {
        case "reactAudio": reactAudio = on
        case "reactDrives": reactDrives = on
        case "reactDisplays": reactDisplays = on
        case "reactStrain": reactStrain = on
        case "reactLowPower": reactLowPower = on
        case "reactScreenshot": reactScreenshot = on
        case "reactDownloads": reactDownloads = on
        case "reactDisk": reactDisk = on
        default: return
        }
        defaults.set(on, forKey: key)
        configureAwareness()
    }
}
