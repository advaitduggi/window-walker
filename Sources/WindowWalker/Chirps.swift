import AVFoundation
import AppKit

/// Tiny synthesized 8-bit sounds for the moments that matter. Off by default; no audio file exists anywhere (every sound is a few notes
/// rendered into a buffer the first time it is needed), so there is nothing to bundle, download or license.
enum Chirp: String, CaseIterable {
    case hello, done, attention, alert, sparkle, tick

    enum Wave { case square, triangle }
    /// frequency in Hz (0 = a rest), seconds, wave
    var notes: [(freq: Double, dur: Double, wave: Wave)] {
        switch self {
        case .hello:     return [(523.25, 0.08, .square), (659.25, 0.08, .square), (783.99, 0.14, .square)]
        case .done:      return [(659.25, 0.07, .square), (987.77, 0.16, .square)]
        case .attention: return [(880, 0.07, .square), (0, 0.05, .square), (880, 0.07, .square)]
        case .alert:     return [(392, 0.10, .triangle), (261.63, 0.20, .triangle)]
        case .sparkle:   return [(1046.5, 0.05, .square), (1318.5, 0.05, .square), (1568, 0.05, .square), (2093, 0.10, .square)]
        case .tick:      return [(880, 0.03, .triangle)]
        }
    }
}

/// What a bubble's `tag` sounds like. The ONE table: a bubble with no entry is silent. (Tags come from `BubbleArt.tag`: an awareness / git icon's
/// name, `heart`, `check`, `cross`, `frown`, `dots`, `claude.waiting`, `claude.done`, `shiny`.)
let chirpTable: [String: Chirp] = [
    "claude.done": .done, "claude.waiting": .attention,
    "check": .done, "trophy": .done, "bell": .done, "batteryFull": .done, "rocket": .done,
    "cross": .alert, "bellFail": .alert, "hot": .alert, "memory": .alert, "diskLow": .alert, "drivePulled": .alert, "btLow": .alert,
    "contextFull": .alert, "force": .alert, "conflict": .alert, "frown": .alert, "dots": .alert,
    "heart": .hello, "shiny": .sparkle,
]

final class Chirps {
    static let shared = Chirps()

    /// Settings (read through `stored`, written by the settings page).
    static var enabled: Bool { UserDefaults.standard.object(forKey: "chirps") as? Bool ?? false }
    static var volume: Double { stored(UserDefaults.standard.object(forKey: "chirpVolume"), 0...1, 0.3) }
    static var quietWhenAudio: Bool { UserDefaults.standard.object(forKey: "chirpQuiet") as? Bool ?? true }
    static var tickOnSmall: Bool { UserDefaults.standard.object(forKey: "chirpTick") as? Bool ?? false }

    private let rate = 44100.0
    private var buffers: [Chirp: AVAudioPCMBuffer] = [:]
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var stopTimer: DispatchSourceTimer?
    private var lastAt: CFTimeInterval = -10
    private var observing = false

    /// Plays `chirp` unless the last one was under 2 s ago (dropped, not queued) or the master switch is off. The quiet gates live in
    /// `AppDelegate.chirpAllowed`, which calls this only when they all pass; previews skip those gates but still come through here.
    func play(_ chirp: Chirp, preview: Bool = false) {
        guard Chirps.enabled else { return }
        let now = CACurrentMediaTime()
        guard preview || now - lastAt >= 2 else { return }   // a preview you asked for is never dropped
        lastAt = now
        guard let buf = buffer(for: chirp), let player = prepare() else { return }
        engine?.mainMixerNode.outputVolume = Float(Chirps.volume.squareRoot())   // this app's own level, never the system volume
        player.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        if !player.isPlaying { player.play() }
        armStop(after: Double(buf.frameLength) / rate + 0.4)
    }

    // MARK: Rendering

    /// Mono 44.1 kHz, peak at most 0.5, every note ramped 5 ms in and out so it never clicks. Rendered once, then cached.
    func buffer(for chirp: Chirp) -> AVAudioPCMBuffer? {
        if let hit = buffers[chirp] { return hit }
        let total = chirp.notes.reduce(0) { $0 + Int(($1.dur * rate).rounded()) }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(total, 1))), let out = buf.floatChannelData?[0] else { return nil }
        var i = 0
        let ramp = Int(0.005 * rate)
        for n in chirp.notes {
            let count = Int((n.dur * rate).rounded())
            for k in 0..<count {
                var s: Float = 0
                if n.freq > 0 {
                    let phase = (Double(k) * n.freq / rate).truncatingRemainder(dividingBy: 1)
                    switch n.wave {
                    case .square: s = phase < 0.5 ? 0.5 : -0.5
                    case .triangle: s = Float((phase < 0.5 ? phase * 4 - 1 : 3 - phase * 4) * 0.5)
                    }
                    let edge = min(k, count - 1 - k)
                    if edge < ramp { s *= Float(edge) / Float(ramp) }
                }
                out[i + k] = s
            }
            i += count
        }
        buf.frameLength = AVAudioFrameCount(total)
        buffers[chirp] = buf
        return buf
    }

    // MARK: Engine (started for a chirp, stopped shortly after it ends)

    private func prepare() -> AVAudioPlayerNode? {
        if engine == nil {
            let e = AVAudioEngine(), p = AVAudioPlayerNode()
            e.attach(p)
            e.connect(p, to: e.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            engine = e; player = p
            if !observing {
                observing = true
                NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in self?.teardown() }   // device switch: rebuild on the next chirp
            }
        }
        guard let e = engine, let p = player else { return nil }
        if !e.isRunning { do { try e.start() } catch { teardown(); return nil } }
        return p
    }

    private func armStop(after seconds: Double) {
        stopTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + seconds)
        t.setEventHandler { [weak self] in self?.teardown() }
        t.resume()
        stopTimer = t
    }

    /// Stops and frees the engine: nothing runs while no chirp plays.
    private func teardown() {
        stopTimer?.cancel(); stopTimer = nil
        player?.stop(); engine?.stop()
        player = nil; engine = nil
    }

    /// One read of whether the default OUTPUT device is running somewhere (some app is playing sound). No listener.
    static func otherAudioPlaying() -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr, dev != 0 else { return false }
        var r = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: UInt32 = 0, s = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &r, 0, nil, &s, &v) == noErr && v != 0
    }
}

extension AppDelegate {
    /// The funnel: every bubble the walker shows (and Claude's waiting / done) reports its tag and tier here, at the moment it appears.
    /// Mapped tags play their chirp when every gate is open; the quiet tier only ticks, and only if that switch is on.
    func bubbleShown(tag: String?, tier: BubbleTier) {
        guard Chirps.enabled, enabled else { return }
        let chirp: Chirp
        if tier == .quiet { guard Chirps.tickOnSmall else { return }; chirp = .tick }
        else { guard let tag, let c = chirpTable[tag] else { return }; chirp = c }
        guard chirpGatesOpen() else { return }
        Chirps.shared.play(chirp)
    }

    private func chirpGatesOpen() -> Bool {
        if meeting || locked || isNightNow || walker.asleep || focusPhase == .focusing { return false }
        if Presence.micRunning() { return false }
        if Chirps.quietWhenAudio, Chirps.otherAudioPlaying() { return false }
        return true
    }

    func setChirps(_ on: Bool) {
        defaults.set(on, forKey: "chirps")
        if on { Chirps.shared.play(.hello, preview: true) }
    }
    func setChirpVolume(_ v: Double) {
        defaults.set(min(max(v, 0), 1), forKey: "chirpVolume")
        Chirps.shared.play(.tick, preview: true)
    }
}
