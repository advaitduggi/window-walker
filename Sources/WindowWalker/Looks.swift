import AppKit

/// Small looks and feels: the ground shadow, the footprints, sleeping in the notch and the trackpad taps. Each is one switch in the panel.
extension AppDelegate {
    func setGroundShadow(_ on: Bool) {
        walker.groundShadow = on
        defaults.set(on, forKey: "groundShadow")
        walker.restartWalk(); refresh()
    }

    func setFootprints(_ on: Bool) {
        walker.footprints = on
        defaults.set(on, forKey: "footprints")
        walker.restartWalk(); refresh()
    }

    /// "Sleep in the notch": takes effect at the next bedtime (a sleeper already lying down gets up and settles again in its new place).
    func setNotchBed(_ on: Bool) {
        walker.notchBed = on
        defaults.set(on, forKey: "notchBed")
        walker.restartNap()
        walker.restartWalk(); refresh()
    }

    func setReactHaptics(_ on: Bool) {
        reactHaptics = on
        defaults.set(on, forKey: "reactHaptics")
        if on { Haptics.play(.pass) }   // a sample tap, so you can feel what you switched on
    }

    /// One tap, if the switch is on and the buddy is on.
    func haptic(_ kind: HapticKind) {
        guard reactHaptics, enabled else { return }
        Haptics.play(kind)
    }
}
