import Foundation

/// The one door for one-shot delays used by the walker and its lanes. Still plain main-queue `asyncAfter` (no repeating timers, no polling);
/// the owner label shows in the SELFTEST state log. A cancelled work item never runs.
///
/// Timer scopes (who owns a delay, and what ends it). `Walker.lifeChanged` calls `Walker.cancelBodyWork()` / `cancelOverlayWork()` when the buddy newly falls asleep, is parked,
/// is hidden by a Space or a meeting, or starts a recall / release; that cancels every item of the scopes below.
///   .body     gesture start / end, mood holds (`holdPack`) and the wait of a mood behind a gesture    (BodyLane)
///   .overlay  short bubbles: icon swaps and their return, the song cover, a delayed announce             (BubbleLane)
///   unscoped  the Presence machine's own sequences (recall, release, spawn, wake-up, hold sleep, watchTransition, seek), the Claude "done"
///             end, trails, Focus / build / calendar / night timers and the self-test traces: a transition never cancels itself, and the states
///             that own the others (Claude done, Focus) end by their own rules.
enum TimerScope: Int { case body, overlay }

enum Scheduler {
    private static var scoped: [TimerScope: [DispatchWorkItem]] = [:]
    /// A cancellable delay owned by a scope (see above). `cancel(_:)` stops every pending one of the scope.
    static func after(_ seconds: Double, owner: String, scope: TimerScope, _ work: @escaping () -> Void) {
        after(seconds, owner: owner, scope: scope, execute: DispatchWorkItem(block: work))
    }
    static func after(_ seconds: Double, owner: String, scope: TimerScope, execute item: DispatchWorkItem) {
        scoped[scope, default: []].removeAll { $0.isCancelled }
        scoped[scope, default: []].append(item)
        after(seconds, owner: owner, execute: item)
    }
    /// Delays of each scope that have not been cancelled (they may have run already: an item stays until the next add / cancel).
    static func pendingCounts() -> (body: Int, overlay: Int) {
        (scoped[.body]?.filter { !$0.isCancelled }.count ?? 0, scoped[.overlay]?.filter { !$0.isCancelled }.count ?? 0)
    }
    @discardableResult
    static func cancel(_ scope: TimerScope) -> Int {
        let items = scoped[scope] ?? []
        if !items.isEmpty { Trace.note("timers", "cancel \(scope) x\(items.count)") }
        scoped[scope] = []
        items.forEach { $0.cancel() }
        return items.count
    }

    static func after(_ seconds: Double, owner: String, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(owner: owner, deadline: .now() + seconds, execute: work)
    }
    static func after(_ seconds: Double, owner: String, execute item: DispatchWorkItem) {
        DispatchQueue.main.asyncAfter(owner: owner, deadline: .now() + seconds, execute: item)
    }
    /// A cancellable one-shot (cancel it to stop it). Not repeating.
    static func timer(_ seconds: Double, owner: String, _ handler: @escaping () -> Void) -> DispatchSourceTimer {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + seconds)
        t.setEventHandler {
            #if SELFTEST
            WWLog.write("after", "owner=\(owner)")
            #endif
            handler()
        }
        t.resume()
        return t
    }
}
