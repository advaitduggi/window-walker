import CoreServices
import Foundation

/// Watches Claude Code's own session registry, `~/.claude/sessions/<pid>.json`. Every running Claude Code session keeps a
/// small file there whose `status` is "busy" (working), "waiting" (blocked on you, see `waitingFor`) or anything else (idle).
/// A file-system event stream on that folder (event-driven, nothing polls) turns changes into session updates, so the sprite
/// follows Claude Code with no hooks and no changes to its settings. Only the small `.json` files are read, never the `.key`s.
///
/// Robustness: Claude rewrites these files in place, so a scan can catch one half-written. An unreadable file keeps its last
/// known state (it is only dropped when the file is really gone or its process is dead), and a turn that ran and finished
/// between two scans is still noticed through the file's `statusUpdatedAt`.
final class ClaudeWatcher {
    /// (session id, new status or nil when the session is gone, previous status or nil, first scan after starting)
    var onUpdate: ((_ session: String, _ status: String?, _ previous: String?, _ initial: Bool) -> Void)?

    private struct Entry { var sid: String; var status: String; var pid: Int; var at: Double }

    private let dir: String
    private var stream: FSEventStreamRef?
    private var bySession: [String: Entry] = [:]   // what we reported last, by session id
    private var byFile: [String: Entry] = [:]      // last good read of each file, to ride out half-written ones

    init(dir: String) { self.dir = dir }

    func start() {
        guard stream == nil else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<ClaudeWatcher>.fromOpaque(info).takeUnretainedValue().scan()
        }
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [dir] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
        scan(initial: true)
    }

    func stop() {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        stream = nil
        bySession = [:]
        byFile = [:]
    }

    private func read(_ name: String) -> Entry? {
        guard let data = FileManager.default.contents(atPath: dir + "/" + name),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sid = o["sessionId"] as? String, let status = o["status"] as? String, let pid = o["pid"] as? Int else { return nil }
        return Entry(sid: sid, status: status, pid: pid, at: (o["statusUpdatedAt"] as? Double) ?? 0)
    }

    /// Reads the registry and reports what changed. Also called on app switches, menu opens and (while a session is active)
    /// every few seconds, so a missed event or a crashed session's stale file cannot leave the sprite in the wrong state.
    func scan(initial: Bool = false) {
        var files: [String: Entry] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".json") {
            if let e = read(name) { files[name] = e }
            else if let kept = byFile[name] { files[name] = kept }   // half-written right now: keep what we knew
        }
        byFile = files
        var now: [String: Entry] = [:]
        for e in files.values where ClaudeWatcher.alive(pid_t(e.pid)) { now[e.sid] = e }

        for (sid, e) in now {
            let old = bySession[sid]
            if old?.status != e.status {
                onUpdate?(sid, e.status, old?.status, initial)
            } else if let old, e.status != "busy", e.status != "waiting", e.at > old.at, old.at > 0 {
                onUpdate?(sid, e.status, "busy", false)   // a whole busy -> idle turn happened between two scans
            }
        }
        for (sid, old) in bySession where now[sid] == nil { onUpdate?(sid, nil, old.status, false) }
        bySession = now
    }

    /// Process ids of the live sessions, newest status change first (the panel's "bring Claude to the front" link).
    func livePids() -> [Int] { bySession.values.sorted { $0.at > $1.at }.map(\.pid) }

    private static func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }
}
