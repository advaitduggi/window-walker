import CoreAudio
import CoreMediaIO
import Foundation

/// Meeting detection: is the camera or the microphone in use by any app on this Mac? Both are event-driven (property
/// listeners fire when a device starts or stops running anywhere), need no permission, and also catch calls in a browser,
/// which watching for specific apps would miss.
final class Presence {
    var onChange: ((Bool) -> Void)?
    private(set) var inMeeting = false

    private var cameraBlocks: [(CMIOObjectID, CMIOObjectPropertyListenerBlock)] = []
    private var cameraListListener: CMIOObjectPropertyListenerBlock?
    private var micDevice: AudioObjectID = 0
    private var micListener: AudioObjectPropertyListenerBlock?
    private var micDeviceListener: AudioObjectPropertyListenerBlock?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        bindCameras()
        bindMic()
        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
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

    private func bindCameras() {
        unbindCameras()
        for id in Presence.cameraIDs() {
            var a = Presence.runningAddress()
            let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
            if CMIOObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main, block) == 0 { cameraBlocks.append((id, block)) }
        }
        // Cameras that are plugged in or removed later.
        var list = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in self?.bindCameras(); self?.refresh() }
        if CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &list, DispatchQueue.main, block) == 0 {
            cameraListListener = block
        }
    }

    private func unbindCameras() {
        for (id, block) in cameraBlocks { var a = Presence.runningAddress(); CMIOObjectRemovePropertyListenerBlock(id, &a, DispatchQueue.main, block) }
        cameraBlocks = []
        if let block = cameraListListener {
            var list = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                 mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                 mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            CMIOObjectRemovePropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &list, DispatchQueue.main, block)
        }
        cameraListListener = nil
    }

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

    private func bindMic() {
        unbindMic()
        micDevice = Presence.defaultInput()
        if micDevice != 0 {
            var a = Presence.runningSomewhere()
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
            if AudioObjectAddPropertyListenerBlock(micDevice, &a, DispatchQueue.main, block) == noErr { micListener = block }
        }
        // The default input can change (headphones with a mic, an external interface).
        var d = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.bindMic(); self?.refresh() }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &d, DispatchQueue.main, block) == noErr { micDeviceListener = block }
    }

    private func unbindMic() {
        if let block = micListener, micDevice != 0 { var a = Presence.runningSomewhere(); AudioObjectRemovePropertyListenerBlock(micDevice, &a, DispatchQueue.main, block) }
        micListener = nil
        if let block = micDeviceListener {
            var d = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &d, DispatchQueue.main, block)
        }
        micDeviceListener = nil
    }
}
