import AppKit

extension AppDelegate {
    var reactionPriority: [Walker.Reaction] { Walker.savedPriority() }

    /// Saves the order (highest first) and rebuilds the bar's walk so the right bubble shows at once.
    func setReactionPriority(_ order: [Walker.Reaction]) {
        if order == Walker.defaultPriority { defaults.removeObject(forKey: "reactionPriority") }
        else { defaults.set(order.map { $0.rawValue }, forKey: "reactionPriority") }
        walker.restartWalk(); walker.requestLayout()
    }
}
