import AppKit

enum FocusPhase { case idle, focusing, breaking }

/// The Focus timer: a focus stretch (the sprite hurries with an hourglass over its head), a cheer when it ends, then a nap
/// for the break, and a "!" when the break is over. One one-shot timer per phase; nothing runs in between.
extension AppDelegate {
    /// "18 min left" / "under a minute left".
    func focusRemainingText() -> String {
        guard let ends = focusEnds else { return "" }
        let left = max(0, ends.timeIntervalSinceNow) / focusUnit
        return left < 1 ? "under a minute left" : "\(Int(left.rounded(.up))) min left"
    }

    /// The subtitle of the Focus switch row.
    func focusSubtitle() -> String {
        switch focusPhase {
        case .idle: return "\(Int(focusMinutes)) min focus, then \(breakMinutes > 0 ? "a \(Int(breakMinutes)) min break" : "no break")"
        case .focusing: return "Focusing: \(focusRemainingText()). Tap to stop"
        case .breaking: return "Break: \(focusRemainingText()). Tap to stop"
        }
    }

    func startFocus() {
        guard enabled else { return }
        cancelFocusTimer()
        focusPhase = .focusing
        focusEnds = Date().addingTimeInterval(focusMinutes * focusUnit)
        if focusNapping { focusNapping = false; forcedNap = false }
        walker.setFocus(true)
        updateNight(); refresh()
        armFocusTimer { [weak self] in self?.focusFinished() }
    }

    /// The focus stretch is over: cheer, then (if there is a break) nap through it.
    private func focusFinished() {
        walker.setFocus(false)
        walker.handle(.celebrate)
        if focusMinutes >= 25 { lastLongFocusAt = Date(); balls.grant(.great) }
        if breakMinutes > 0 {
            focusPhase = .breaking
            focusEnds = Date().addingTimeInterval(breakMinutes * focusUnit)
            if focusNap { focusNapping = true; forcedNap = true }
            updateNight(); refresh()
            armFocusTimer { [weak self] in self?.breakFinished() }
        } else {
            endFocus()
        }
        updateIcon()
    }

    /// The break is over: wake up and say so.
    private func breakFinished() {
        endFocus()
        walker.handle(.oneShot(Bubble.exclaimArt, delay: 0.5, sync: .afterEnd))
    }

    /// Back to idle (also when the person turns the switch off).
    func endFocus() {
        cancelFocusTimer()
        focusPhase = .idle
        focusEnds = nil
        walker.setFocus(false)
        if focusNapping { focusNapping = false; forcedNap = false }
        updateNight(); refresh(); updateIcon()
    }

    func stopFocus() { endFocus() }

    private func armFocusTimer(_ fire: @escaping () -> Void) {
        guard let ends = focusEnds else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + max(ends.timeIntervalSinceNow, 0.05), leeway: .milliseconds(200))
        t.setEventHandler(handler: fire)
        t.resume()
        focusTimer = t
    }

    func cancelFocusTimer() { focusTimer?.cancel(); focusTimer = nil }

    func setFocusLength(_ minutes: Double) { focusMinutes = minutes; defaults.set(minutes, forKey: "focusLength") }
    func setBreakLength(_ minutes: Double) { breakMinutes = minutes; defaults.set(minutes, forKey: "focusBreak") }
    func setFocusNap(_ on: Bool) { focusNap = on; defaults.set(on, forKey: "focusNap") }
}
