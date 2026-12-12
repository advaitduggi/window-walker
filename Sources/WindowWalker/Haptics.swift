import AppKit

/// A tiny tap on the trackpad for the moments that matter, felt only while a finger rests on it. No sound, no permission.
/// (`reactHaptics` in the settings; the taps are fired by `AppDelegate.haptic`.)
enum HapticKind { case waiting, done, pass, fail }

enum Haptics {
    #if SELFTEST
    static var log: [String] = []
    #endif

    static func play(_ kind: HapticKind) {
        #if SELFTEST
        log.append("\(kind)")
        #endif
        let p = NSHapticFeedbackManager.defaultPerformer
        func tap(_ pattern: NSHapticFeedbackManager.FeedbackPattern) { p.perform(pattern, performanceTime: .now) }
        switch kind {
        case .waiting: tap(.levelChange)                                   // Claude needs you: one firm tap
        case .pass: tap(.generic)
        case .done, .fail:                                                 // done: two light taps; a failure: two firm ones
            let pattern: NSHapticFeedbackManager.FeedbackPattern = kind == .done ? .generic : .levelChange
            tap(pattern)
            DispatchQueue.main.asyncAfter(owner: "Haptics.tap", deadline: .now() + 0.18) { tap(pattern) }
        }
    }
}
