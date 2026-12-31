import AppKit

// MARK: - Beat sheets: one cue, one clock
//
// A cue used to be two loose halves: the body half took a lease, the bubble half was a separate delayed call (a render-server animation with a
// begin time, or an unscoped timer for the chirp) whose delay was worked out once from the lease and never looked at again. Cancel the body
// (sleep, hide, a recall, a newer cue) and the bubble still came. A beat sheet puts the steps of one cue on one list: each beat is a time
// ("0.3 s after the start", "at the body's peak", "when the body ends") and an action. One player schedules them under the `.overlay` timer
// scope, so every state change that cancels the cue's other delays cancels its beats in the same breath.
//
// Rules (each has a self-test):
//  - A beat runs at most once, in time order (ties keep the order given), never before its time.
//  - A beat whose timer fires more than `lateTolerance` after its time is dropped, never played late.
//  - Entering a quiet state (asleep, parked, Space-hidden, suppressed, transitioning) or `resetBody` drops every pending beat.
//  - A sheet with `link == .required` loses its remaining beats when its body lease ends cancelled, dropped or preempted; `.bodyLeads` and
//    `.independent` sheets carry on (a "!" must still show when the hop was skipped).
//  - A sheet with an `owner` replaces the pending sheet of the same owner (a newer heart supersedes an older heart).
//  - Times that depend on the body (peak, end) read the running lease; with none they use their own fallback. Nothing waits longer than `cap`.

struct Beat {
    enum At {
        case offset(Double)          // seconds after the sheet starts
        case peak(fallback: Double)  // at the body lease's peak
        case end(fallback: Double)   // just after the body lease ends
    }
    let at: At
    let name: String
    let run: () -> Void
}

final class BeatSheet {
    let cue: CueID
    let link: CueLink
    let owner: String?
    var pending: Int
    var dead = false
    init(cue: CueID, link: CueLink, owner: String?, count: Int) { self.cue = cue; self.link = link; self.owner = owner; self.pending = count }
}

enum BeatPlan {
    static let cap = 4.0              // no beat waits longer than this
    static let lateTolerance = 1.0    // a timer that fires later than this after its time is dropped
    static let endLag = 0.05          // "after the body ends" means a hair after

    /// Seconds from `now` at which the beat should run. Pure: the lease is passed in, so the rule can be tested without a clock.
    static func delay(_ at: Beat.At, now: CFTimeInterval, lease: BodyLease?) -> Double {
        let raw: Double
        switch at {
        case let .offset(s): raw = s
        case let .peak(fb): raw = (lease.map { $0.endsAt > now } ?? false) ? max(0, lease!.peakAt - now) : fb
        case let .end(fb): raw = (lease.map { $0.endsAt > now } ?? false) ? lease!.endsAt - now + endLag : fb
        }
        return min(max(raw, 0), cap)
    }
    /// A timer that was due at `due` and fires at `fired`: still worth running?
    static func isLate(due: CFTimeInterval, fired: CFTimeInterval) -> Bool { fired - due > lateTolerance }
}

extension Walker {
    /// Starts a sheet. Returns the cue id the beats run under (the running lease's, else the active cue's, else a fresh one). Empty lists do nothing.
    @discardableResult
    func playBeats(link: CueLink = .independent, owner: String? = nil, _ beats: [Beat]) -> CueID {
        let now = CACurrentMediaTime()
        let lease = bodyLease
        let cue = lease?.cue ?? overlayCue()
        guard !beats.isEmpty else { return cue }
        if let owner { cancelBeats(owner: owner, why: "replaced") }
        let sheet = BeatSheet(cue: cue, link: link, owner: owner, count: beats.count)
        beatSheets.append(sheet)
        Trace.note("beat", "start cue=\(cue) n=\(beats.count) link=\(link)\(owner.map { " owner=\($0)" } ?? "")")
        #if SELFTEST
        WWLog.write("beat", "start cue=\(cue) n=\(beats.count) link=\(link) owner=\(owner ?? "-")")
        #endif
        // Time order; equal times keep the order they were given (a stable sort).
        let plan = beats.enumerated().map { ($0.offset, $0.element, BeatPlan.delay($0.element.at, now: now, lease: lease)) }
            .sorted { $0.2 != $1.2 ? $0.2 < $1.2 : $0.0 < $1.0 }
        for (_, beat, d) in plan {
            let due = now + d
            Scheduler.after(d, owner: "Beat.\(beat.name)", scope: .overlay) { [weak self, weak sheet] in
                guard let self, let sheet else { return }
                self.fireBeat(beat, of: sheet, due: due)
            }
        }
        return cue
    }

    private func fireBeat(_ beat: Beat, of sheet: BeatSheet, due: CFTimeInterval) {
        guard !sheet.dead, sheet.pending > 0 else { return }
        sheet.pending -= 1
        defer { if sheet.pending == 0 { sheet.dead = true; beatSheets.removeAll { $0 === sheet } } }
        if BeatPlan.isLate(due: due, fired: CACurrentMediaTime()) { traceBeat("drop", beat, sheet, "late"); return }
        traceBeat("fire", beat, sheet, nil)
        let saved = activeCue
        activeCue = sheet.cue   // anything the beat starts (a bubble, an icon swap) belongs to this cue
        beat.run()
        activeCue = saved
    }

    private func traceBeat(_ what: String, _ beat: Beat, _ sheet: BeatSheet, _ why: String?) {
        Trace.note("beat", "\(what) cue=\(sheet.cue) \(beat.name)\(why.map { " (\($0))" } ?? "")")
        #if SELFTEST
        WWLog.write("beat", "\(what) cue=\(sheet.cue) name=\(beat.name) why=\(why ?? "-")")
        beatLog.append("\(what):\(beat.name)")
        #endif
    }

    /// Drops every pending beat of the sheets that match. The timers of dead sheets still fire later and do nothing.
    @discardableResult
    func cancelBeats(cue: CueID? = nil, owner: String? = nil, why: String) -> Int {
        var n = 0
        for s in beatSheets where (cue == nil || s.cue == cue) && (owner == nil || s.owner == owner) && !s.dead {
            n += s.pending; s.dead = true
            Trace.note("beat", "cancel cue=\(s.cue) pending=\(s.pending) (\(why))")
            #if SELFTEST
            WWLog.write("beat", "cancel cue=\(s.cue) pending=\(s.pending) why=\(why)")
            beatLog.append("cancel:\(s.owner ?? "-")")
            #endif
        }
        beatSheets.removeAll { $0.dead }
        return n
    }

    /// The body lease of `cue` ended. A `.required` sheet does not outlive a body that never finished.
    func beatsBodyEnded(cue: CueID, _ why: CueEnd) {
        guard why == .cancelled || why == .dropped || why == .preempted else { return }
        for s in beatSheets where s.cue == cue && s.link == .required && !s.dead { cancelBeats(cue: cue, why: "body \(why.rawValue)"); break }
    }

    /// Pending beats, for the debug view and the self-test.
    var beatsPending: Int { beatSheets.filter { !$0.dead }.reduce(0) { $0 + $1.pending } }
}
