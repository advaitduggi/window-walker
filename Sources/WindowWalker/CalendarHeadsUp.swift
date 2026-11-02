import EventKit
import Foundation

/// A heads-up shortly before your next calendar event. One one-shot timer is aimed at the next heads-up (not polled), and it
/// is re-aimed when the calendar changes (`EKEventStoreChanged`). Calendar access is asked for only when the setting is
/// turned on; nothing is read, stored or sent anywhere: only the next event's title and start time are kept in memory.
final class CalendarHeadsUp {
    struct Upcoming: Equatable {
        var id: String
        var title: String
        var start: Date
    }

    var onHeadsUp: ((Upcoming) -> Void)?
    var lead: TimeInterval = 300 { didSet { if oldValue != lead { reschedule() } } }
    /// The self-test supplies events here instead of EventKit.
    var testEvents: [Upcoming]?

    private let store = EKEventStore()
    private var timer: DispatchSourceTimer?
    private var observer: NSObjectProtocol?
    private var alerted = Set<String>()
    private(set) var running = false

    static var denied: Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted: return true
        default: return false
        }
    }

    private static var authorized: Bool {
        if #available(macOS 14, *) { return EKEventStore.authorizationStatus(for: .event) == .fullAccess }
        return EKEventStore.authorizationStatus(for: .event).rawValue == 3   // .authorized (deprecated name) before macOS 14
    }

    /// Starts watching. `granted` is told whether calendar access is available (asking the person the first time).
    func start(_ granted: @escaping (Bool) -> Void) {
        guard !running else { granted(true); return }
        let begin = { [weak self] in
            guard let self else { return }
            self.running = true
            self.observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: self.store, queue: .main) { [weak self] _ in self?.reschedule() }
            self.reschedule()
            granted(true)
        }
        if testEvents != nil || CalendarHeadsUp.authorized { begin(); return }
        guard !CalendarHeadsUp.denied else { granted(false); return }
        let done: (Bool, Error?) -> Void = { ok, _ in DispatchQueue.main.async { ok ? begin() : granted(false) } }
        if #available(macOS 14, *) { store.requestFullAccessToEvents(completion: done) } else { store.requestAccess(to: .event, completion: done) }
    }

    func stop() {
        timer?.cancel(); timer = nil
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = nil
        running = false
    }

    /// Events starting in the next 24 hours (not all-day, not cancelled, not declined), soonest first.
    private func upcoming(after now: Date) -> [Upcoming] {
        if let t = testEvents { return t.filter { $0.start > now }.sorted { $0.start < $1.start } }
        let pred = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(24 * 3600), calendars: nil)
        return store.events(matching: pred)
            .filter { !$0.isAllDay && $0.status != .canceled && $0.startDate > now }
            .filter { e in !(e.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined } }
            .sorted { $0.startDate < $1.startDate }
            .map { Upcoming(id: "\($0.eventIdentifier ?? $0.title ?? "?")@\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Event", start: $0.startDate) }
    }

    /// Fires any heads-up that is already due, and aims the timer at the next one.
    func reschedule() {
        timer?.cancel(); timer = nil
        guard running else { return }
        let now = Date()
        for e in upcoming(after: now) where !alerted.contains(e.id) {
            if e.start.addingTimeInterval(-lead) <= now {
                alerted.insert(e.id)
                onHeadsUp?(e)
                continue
            }
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(wallDeadline: .now() + e.start.addingTimeInterval(-lead).timeIntervalSince(now), leeway: .seconds(1))
            t.setEventHandler { [weak self] in self?.reschedule() }
            t.resume()
            timer = t
            break
        }
    }
}
