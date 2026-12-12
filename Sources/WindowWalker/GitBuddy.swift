import AppKit

/// Git buddy: `windowwalker://git/<ok|fail|conflict>?kind=<push|pull|fetch|clone|merge|rebase|cherry-pick|revert|commit|ci>&force=<0|1>`.
/// The zsh hook (Scripts/build-hook.zsh, installed by `Scripts/build-hooks.sh install`) sends these when a git command ends, and
/// `gh run watch` / `gh pr checks` count as "ci". Everything here is a one-shot reaction, so nothing is shown while a command runs
/// and nothing is polled: a push cheers with a rocket, a force push flinches, a pull or fetch gets a download arrow, a merge or
/// rebase a branch icon, a conflict a shake with a red "!", a commit a quiet tick, green CI a cheer and anything that fails a red cross.
extension AppDelegate {
    func handleGit(_ event: String, kind: String, force: Bool) {
        guard reactGit, enabled else { return }
        switch event {
        case "ok":
            switch kind {
            case "push":
                if force { walker.verdict(Bubble.git(.force), ok: false, seconds: 3, mood: .pain); raiseIssue("Force push", "A push rewrote history on the remote", symbol: "arrow.up.circle.fill") } else { walker.verdict(Bubble.git(.rocket), ok: true, seconds: 3) }
            case "pull", "fetch", "clone": walker.handle(.oneShot(Bubble.git(.download), duration: 2))
            case "merge", "rebase", "cherry-pick", "revert": walker.handle(.oneShot(Bubble.git(.merge), duration: 2))
            case "commit": walker.handle(.oneShot(Bubble.named("check"), duration: 1.2, tier: .quiet))
            case "ci": walker.verdict(Bubble.named("check"), ok: true, seconds: 3)
            default: break
            }
        case "conflict": walker.verdict(Bubble.git(.conflict), ok: false, seconds: 4); raiseIssue("Merge conflict", "Git stopped on a conflict that needs you", symbol: "arrow.triangle.merge")
        case "fail": walker.verdict(Bubble.named("cross"), ok: false, seconds: 3); raiseIssue("A git command failed", "\(kind) did not finish", symbol: "exclamationmark.triangle.fill")
        default: break
        }
    }

    func setReactGit(_ on: Bool) {
        reactGit = on
        defaults.set(on, forKey: "reactGit")
    }
}
