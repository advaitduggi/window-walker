import AppKit

/// The progress trail: a thin line along the menu bar's edge, behind the sprite, for anything that takes a while. Builds show a
/// shimmer in their tool's colour; a task you start yourself (`windowwalker://task/start?id=render&label=Export&color=orange`) can also
/// report its progress (`task/progress?id=render&progress=0.4`) and fills the line as it goes. `done` and `fail` flash the line green or
/// red, show a verdict bubble and cheer or shake the sprite's head. Up to three lanes stack. Event-driven: the line changes only when
/// something is sent, and the shimmer and the fill are render-server animations.
struct TaskItem {
    var label: String
    var color: NSColor
    var progress: Double?
    var icon: String?
    var started = Date()
    var updated = Date()
}

extension BuildTool {
    var trailColor: NSColor {
        switch self {
        case .xcode: return .systemBlue
        case .swift: return .systemOrange
        case .npm: return .systemRed
        case .cargo: return .systemBrown
        case .test: return .systemTeal
        case .make, .other: return .systemGray
        }
    }
}

extension AppDelegate {
    static func taskColor(_ name: String?) -> NSColor {
        switch (name ?? "").lowercased() {
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "teal": return .systemTeal
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "gray", "grey": return .systemGray
        default: return .systemBlue
        }
    }

    /// `windowwalker://task/<start|progress|done|fail|end|reset>?id=<id>&label=<text>&color=<name>&progress=<0-1>&icon=<bubble>`
    func handleTask(_ action: String, id: String, label: String?, color: String?, progress: Double?, icon: String?) {
        guard reactTrail, enabled else { return }
        let p = progress.map { min(max($0, 0), 1) }
        switch action {
        case "start":
            tasks[id] = TaskItem(label: label ?? id, color: AppDelegate.taskColor(color), progress: p, icon: icon)
        case "progress":
            var t = tasks[id] ?? TaskItem(label: label ?? id, color: AppDelegate.taskColor(color), progress: p, icon: icon)
            if let p { t.progress = p }
            if let label { t.label = label }
            t.updated = Date()
            tasks[id] = t
        case "done", "fail":
            let t = tasks.removeValue(forKey: id)
            let ok = action == "done"
            finishLane("task:\(id)", ok: ok)
            walker.verdict(icon.flatMap { Bubble.named($0) } ?? t?.icon.flatMap { Bubble.named($0) } ?? Bubble.named(ok ? "check" : "cross"), ok: ok, seconds: 2.5)
            if !ok { raiseIssue("\(t?.label ?? "A task") failed", "It reported an error", symbol: "xmark.octagon.fill") }
        case "end": tasks[id] = nil
        case "reset": tasks = [:]
        default: return
        }
        applyTrails()
        refresh()
    }

    /// The finished lane stays a moment in green or red, then goes (one one-shot timer).
    func finishLane(_ lane: String, ok: Bool) {
        finishingLanes[lane] = ok
        DispatchQueue.main.asyncAfter(owner: "Tasks.finishLane", deadline: .now() + 1.4) { [weak self] in
            self?.finishingLanes[lane] = nil
            self?.applyTrails()
        }
    }

    /// Shows the running builds (a shimmer), your tasks (their progress) and the lanes that just finished, newest last, three at most.
    func applyTrails() {
        guard reactTrail else { walker.setTrails([]); return }
        var lanes: [Walker.TrailLane] = []
        for (id, b) in builds.sorted(by: { $0.value.at < $1.value.at }) { lanes.append(.init(id: "build:\(id)", color: b.tool.trailColor, progress: nil)) }
        for (id, t) in tasks.sorted(by: { $0.value.started < $1.value.started }) { lanes.append(.init(id: "task:\(id)", color: t.color, progress: t.progress)) }
        for (id, ok) in finishingLanes.sorted(by: { $0.key < $1.key }) { lanes.append(.init(id: id, color: ok ? .systemGreen : .systemRed, progress: 1)) }
        walker.setTrails(Array(lanes.suffix(3)))

        // A task whose sender died never says it finished: give up on it after an hour (one one-shot timer, aimed at the earliest).
        taskTimer?.cancel(); taskTimer = nil
        guard let first = tasks.values.map(\.updated).min() else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + max(first.addingTimeInterval(taskTTL).timeIntervalSinceNow, 0.2), leeway: .seconds(5))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.tasks = self.tasks.filter { Date().timeIntervalSince($0.value.updated) < self.taskTTL }
            self.applyTrails(); self.refresh()
        }
        timer.resume()
        taskTimer = timer
    }

    /// The hero card's words for what is running: "Export · 40%".
    var newestTaskText: String? {
        guard let t = tasks.values.max(by: { $0.started < $1.started }) else { return nil }
        return t.progress.map { "\(t.label) · \(Int(($0 * 100).rounded()))%" } ?? "\(t.label)…"
    }

    func setReactTrail(_ on: Bool) {
        reactTrail = on; defaults.set(on, forKey: "reactTrail")
        if !on { tasks = [:]; finishingLanes = [:] }
        applyTrails()
        refresh()
    }
}
