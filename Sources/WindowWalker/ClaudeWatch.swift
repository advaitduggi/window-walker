import CoreServices
import Foundation

/// Watches Claude Code's own session registry, `~/.claude/sessions/<pid>.json`. Every running Claude Code session keeps a
/// small file there whose `status` is "busy" (working), "waiting" (blocked on you, see `waitingFor`) or anything else (idle).
/// A file-system event stream on that folder (event-driven, nothing polls) turns changes into session updates, so the sprite
/// follows Claude Code with no hooks and no changes to its settings. Only the small `.json` files are read, never the `.key`s.
final class ClaudeWatcher {
    /// (session id, new status or nil when the session is gone, previous status or nil, first scan after starting)
    var onUpdate: ((_ session: String, _ status: String?, _ previous: String?, _ initial: Bool) -> Void)?

    private let dir: String
    private var stream: FSEventStreamRef?
    private var last: [String: String] = [:]

    init(dir: String) { self.dir = dir }

    func start() {
        guard stream == nil else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<ClaudeWatcher>.fromOpaque(info).takeUnretainedValue().scan()
        }
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [dir] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
        scan(initial: true)
    }

    func stop() {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        stream = nil
        last = [:]
    }

    /// Reads the registry and reports what changed. Also called on app switches, so a session whose process died without
    /// cleaning up its file (a crash) is dropped soon after.
    func scan(initial: Bool = false) {
        var now: [String: String] = [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        for name in names where name.hasSuffix(".json") {
            guard let data = FileManager.default.contents(atPath: dir + "/" + name),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sid = o["sessionId"] as? String, let status = o["status"] as? String,
                  let pid = o["pid"] as? Int, ClaudeWatcher.alive(pid_t(pid)) else { continue }
            now[sid] = status
        }
        for (sid, st) in now where last[sid] != st { onUpdate?(sid, st, last[sid], initial) }
        for (sid, prev) in last where now[sid] == nil { onUpdate?(sid, nil, prev, false) }
        last = now
    }

    private static func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }
}
