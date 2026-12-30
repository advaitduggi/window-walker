import AppKit

// MARK: - Pose guard: invariants, freeze holds and one reconcile
//
// The body's state lives in several places at once: the lifecycle flags (`life`), the art (`artKey`, `packState`, `transientPack`), the layer's animation
// keys (`walk`, `frames`, `gesture#<cue>`) and the layer's clock (`speed`). Each lane keeps them in step, but a lost end timer or a cancelled hold used
// to leave them apart (a sleeper playing walk pictures, a gesture's last picture frozen in the air). `poseViolations()` names every mismatch and
// `reconcilePose()` repairs it. Both only run on events (a lease deadline, a state change settling, the debug view): no polling.
extension Walker {
    /// Frozen layer clock: a counted hold, so two users (a battle's hit stop, anything later) can never thaw each other early or forget to thaw.
    func holdFreeze(_ who: String) {
        let first = freezeHolds.isEmpty
        freezeHolds.insert(who)
        guard first else { return }
        let t = spriteLayer.convertTime(CACurrentMediaTime(), from: nil)
        spriteLayer.speed = 0; spriteLayer.timeOffset = t
        Trace.note("freeze", "hold \(who)")
    }
    func releaseFreeze(_ who: String) {
        freezeHolds.remove(who)
        guard freezeHolds.isEmpty else { return }
        thawLayer()
        Trace.note("freeze", "release \(who)")
    }
    func thawLayer() { spriteLayer.speed = 1; spriteLayer.timeOffset = 0; spriteLayer.beginTime = 0 }

    /// Standing-pose art that only a lease or a held mood may show; with neither it is stale.
    private var showsGestureArt: Bool { artKey == "cheer" || artKey == "sad" || artKey == "pain" || artKey.hasPrefix("x:") }

    /// What does not add up right now. Empty = consistent. Pure: changes nothing. Pass `settled: true` only from a moment when no sequence is mid-way.
    func poseViolations(settled: Bool = true) -> [String] {
        var v: [String] = []
        if spriteLayer.speed == 0, freezeHolds.isEmpty { v.append("frozen with no holder") }
        if !freezeHolds.isEmpty, spriteLayer.speed != 0 { v.append("holder but running") }
        let keys = (spriteLayer.animationKeys() ?? []) + (bodyLayer.animationKeys() ?? [])
        if asleep, !inBed, !stirring, !tucking, !transitioning {
            if keys.contains("walk") { v.append("asleep with a walk timeline") }
            if !sleepsUpright, keys.contains("frames") || gesturePlaying { v.append("asleep lying down but pictures animate") }
            if packLoader != nil, packState != .sleep { v.append("asleep but art is \(packState)") }
        }
        if settled, !asleep, !transitioning, window.isVisible, bodyLease == nil, transientPack == nil, packHold == nil, claude != .waiting, faceOff == nil {
            if showsGestureArt { v.append("stale \(artKey) art with no lease or hold") }
            if gesturePlaying { v.append("gesture animation with no lease") }
        }
        return v
    }

    /// Repairs whatever `poseViolations` finds, the cheap way each time. Logs what it fixed (debug view / state log).
    func reconcilePose(why: String) {
        let v = poseViolations()
        guard !v.isEmpty else { return }
        Trace.note("reconcile", "\(why): \(v.joined(separator: "; "))")
        #if SELFTEST
        WWLog.write("reconcile", "\(why): \(v.joined(separator: "; "))")
        #endif
        txBegin(); defer { txCommit() }
        if spriteLayer.speed == 0, freezeHolds.isEmpty { thawLayer() }
        if !freezeHolds.isEmpty, spriteLayer.speed != 0 { freezeHolds = []; Trace.note("freeze", "holders cleared (layer was running)") }
        if asleep { healSleepPose() }
        else if v.contains(where: { $0.hasPrefix("stale") || $0.hasPrefix("gesture") }) { restoreArt() }
    }
}
