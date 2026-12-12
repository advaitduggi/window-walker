import CoreAudio
import CoreMediaIO
import Foundation

/// Meeting detection: is the camera or the microphone in use by any app on this Mac? Both are event-driven (property
/// listeners fire when a device starts or stops running anywhere), need no permission, and also catch calls in a browser,
/// which watching for specific apps would miss.
final class Presence {
    var onChange: ((Bool) -> Void)?
    private(set) var inMeeting = false

    private var cameraBlocks: [CMIOObjectID: CMIOObjectPropertyListenerBlock] = [:]
    private var cameraListListener: CMIOObjectPropertyListenerBlock?
    private var resyncPending = false
    private var micDevice: AudioObjectID = 0
    private var micListener: AudioObjectPropertyListenerBlock?
    private var micDeviceListener: AudioObjectPropertyListenerBlock?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        addGlobalListeners()
        syncCameras()
        bindMic()
        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        removeGlobalListeners()
        unbindCameras()
        unbindMic()
        if inMeeting { inMeeting = false; onChange?(false) }
    }

    private func refresh() {
        let now = Presence.cameraRunning() || Presence.micRunning()
        guard now != inMeeting else { return }
        inMeeting = now
        onChange?(now)
    }

    // MARK: Camera (CoreMediaIO)

    private static func cameraIDs() -> [CMIOObjectID] {
        var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                          mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                          mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &a, 0, nil, &size) == 0, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &a, 0, nil, size, &used, &ids) == 0 else { return [] }
        return ids
    }

    private static func runningAddress() -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    static func cameraRunning() -> Bool {
        for id in cameraIDs() {
            var a = runningAddress()
            var running: UInt32 = 0, used: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &running) == 0, running != 0 { return true }
        }
        return false
    }

    private static func listAddress() -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    /// Registers the two system-wide listeners (camera list, default input) exactly once per `start`. They are never
    /// removed and re-added from inside their own callbacks: doing that made every callback trigger the next one (a
    /// feedback loop that pinned a core and grew the listener table).
    private func addGlobalListeners() {
        var list = Presence.listAddress()
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleResync() }
        if CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &list, DispatchQueue.main, block) == 0 {
            cameraListListener = block
        }
        var d = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let mic: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleResync() }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &d, DispatchQueue.main, mic) == noErr { micDeviceListener = mic }
    }

    private func removeGlobalListeners() {
        if let block = cameraListListener {
            var list = Presence.listAddress()
            CMIOObjectRemovePropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &list, DispatchQueue.main, block)
        }
        cameraListListener = nil
        if let block = micDeviceListener {
            var d = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &d, DispatchQueue.main, block)
        }
        micDeviceListener = nil
    }

    /// Device lists change in bursts, so any number of callbacks collapse into one re-sync shortly afterwards.
    private func scheduleResync() {
        guard started, !resyncPending else { return }
        resyncPending = true
        DispatchQueue.main.asyncAfter(owner: "Presence.scheduleResync", deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.resyncPending = false
            guard self.started else { return }
            self.syncCameras()
            self.bindMic()
            self.refresh()
        }
    }

    /// Adds a listener only for cameras that appeared and drops only those that went away; unchanged cameras are untouched.
    private func syncCameras() {
        let ids = Set(Presence.cameraIDs())
        for id in cameraBlocks.keys where !ids.contains(id) { unbindCamera(id) }
        for id in ids where cameraBlocks[id] == nil {
            var a = Presence.runningAddress()
            let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
            if CMIOObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main, block) == 0 { cameraBlocks[id] = block }
        }
    }

    private func unbindCamera(_ id: CMIOObjectID) {
        guard let block = cameraBlocks.removeValue(forKey: id) else { return }
        var a = Presence.runningAddress()
        CMIOObjectRemovePropertyListenerBlock(id, &a, DispatchQueue.main, block)
    }

    private func unbindCameras() { for id in Array(cameraBlocks.keys) { unbindCamera(id) } }

    // MARK: Microphone (CoreAudio, the default input device)

    private static func defaultInput() -> AudioObjectID {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr else { return 0 }
        return dev
    }

    private static func runningSomewhere() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func micRunning() -> Bool {
        let dev = defaultInput()
        guard dev != 0 else { return false }
        var a = runningSomewhere()
        var v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr && v != 0
    }

    /// Listens to the current default input device. Does nothing when that device is already the one being listened to.
    private func bindMic() {
        let dev = Presence.defaultInput()
        guard dev != micDevice || (dev != 0 && micListener == nil) else { return }
        unbindMic()
        micDevice = dev
        guard dev != 0 else { return }
        var a = Presence.runningSomewhere()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        if AudioObjectAddPropertyListenerBlock(dev, &a, DispatchQueue.main, block) == noErr { micListener = block }
    }

    private func unbindMic() {
        if let block = micListener, micDevice != 0 { var a = Presence.runningSomewhere(); AudioObjectRemovePropertyListenerBlock(micDevice, &a, DispatchQueue.main, block) }
        micListener = nil
        micDevice = 0
    }
}
