import AppKit

/// What was built or run, so the bubble can wear the tool's own badge (like Claude's spark).
enum BuildTool: String {
    case xcode, swift, npm, cargo, make, test, other
    init(name: String) { self = BuildTool(rawValue: name.lowercased()) ?? .other }
    var title: String {
        switch self {
        case .xcode: return "Xcode"
        case .swift: return "Swift"
        case .npm: return "npm"
        case .cargo: return "Cargo"
        case .make: return "make"
        case .test: return "Tests"
        case .other: return "a build"
        }
    }
}

enum BuildPhase: String { case workA, workB, pass, fail }

/// Build buddy: `windowwalker://build/<start|pass|fail|end|reset>?tool=<xcode|swift|npm|cargo|make|other>&id=<shell pid>`.
/// The zsh hook (`Scripts/build-hooks.sh install`) sends these when xcodebuild / swift / npm / cargo / make and friends start
/// and finish, so it is event-driven: nothing is watched or polled. While builds run the sprite wears a hammer bubble with the
/// tool's badge; when one ends it cheers (check) or shakes its head (cross) with the same badge. Several builds can run at once.
extension AppDelegate {
    func handleBuild(_ action: String, tool: BuildTool, id: String) {
        guard reactBuild, enabled else { return }
        switch action {
        case "start": builds[id] = (tool, Date())
        case "pass", "fail":
            let used = builds.removeValue(forKey: id)?.tool ?? tool
            finishLane("build:\(id)", ok: action == "pass")
            applyBuild()   // the hammer goes first, then the result shows on its own
            walker.buildResult(used, ok: action == "pass")
            if action != "pass" { raiseIssue("A build failed", "\(used.rawValue) reported an error", symbol: "hammer.fill") }
            haptic(action == "pass" ? .pass : .fail)
            return
        case "end": builds[id] = nil   // cancelled (Ctrl-C): no verdict
        case "reset": builds = [:]
        default: return
        }
        applyBuild()
    }

    /// Shows the newest running build (or none) and aims the one timer at the earliest give-up time: a shell that dies
    /// mid-build never says it finished.
    func applyBuild() {
        let now = Date()
        builds = builds.filter { now.timeIntervalSince($0.value.at) < buildTTL }
        let newest = builds.values.max { $0.at < $1.at }?.tool
        if newest != walker.buildTool {
            walker.setBuild(newest)
            refresh()
        }
        applyTrails()
        buildTimer?.cancel(); buildTimer = nil
        guard let first = builds.values.map(\.at).min() else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + max(first.addingTimeInterval(buildTTL).timeIntervalSinceNow, 0.2), leeway: .seconds(1))
        timer.setEventHandler { [weak self] in self?.applyBuild() }
        timer.resume()
        buildTimer = timer
    }

    func setReactBuild(_ on: Bool) {
        reactBuild = on; defaults.set(on, forKey: "reactBuild")
        if !on { builds = [:]; applyBuild() }
    }
}
