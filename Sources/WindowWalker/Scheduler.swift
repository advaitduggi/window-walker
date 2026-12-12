import Foundation

/// The one door for one-shot delays used by the walker and its lanes. Still plain main-queue `asyncAfter` (no repeating timers, no polling);
/// the owner label shows in the SELFTEST state log. A cancelled work item never runs.
enum Scheduler {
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
