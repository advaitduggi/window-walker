import AppKit

/// The mini-games that live in the menu bar. The "Games" chip in the panel lists them; add a case here and a start branch in
/// `AppDelegate.play(_:)` to add another.
enum MiniGame: String, CaseIterable {
    case runner, flappy

    var title: String {
        switch self { case .runner: return "Menu Bar Runner"; case .flappy: return "Flappy Buddy" }
    }
    var hint: String {
        switch self { case .runner: return "Jump the cacti · Space (twice = double jump)"; case .flappy: return "Flap through the pipes · Space" }
    }
    var symbol: String {
        switch self { case .runner: return "figure.run"; case .flappy: return "bird" }
    }
}

extension AppDelegate {
    /// The Games chip: a small menu of games under the pointer. Picking one closes the panel and starts it.
    func showGamesMenu() {
        let menu = NSMenu(title: "Games")
        for g in MiniGame.allCases {
            let item = NSMenuItem(title: g.title, action: #selector(pickGame(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = g.rawValue
            item.image = NSImage(systemSymbolName: g.symbol, accessibilityDescription: nil)
            item.toolTip = g.hint
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc func pickGame(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let g = MiniGame(rawValue: raw) else { return }
        panel.close()
        play(g)
    }

    func play(_ game: MiniGame) {
        switch game { case .runner: startGame(); case .flappy: startFlappy() }
    }
}

extension MiniGame {
    /// True while any menu bar game is open (only one at a time).
    static var active: Bool { RunnerGame.current != nil || FlappyGame.current != nil }
    static func stopAll() { RunnerGame.stop(); FlappyGame.stop() }
}

extension AppDelegate {
    func startFlappy() {
        guard enabled, !meeting, !walker.asleep, walker.window.isVisible, !MiniGame.active else { return }
        _ = FlappyGame.start(walker: walker, onCrash: { [weak self] in self?.haptic(.fail) }, onEnd: { [weak self] in self?.panel.refreshLive() })
    }
}
