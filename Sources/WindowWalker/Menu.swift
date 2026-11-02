import AppKit
import ServiceManagement

/// A small box that a menu section's on/off switch uses to grey out the rows that depend on it.
private final class DimGroup {
    var rows: [Dimmable] = []
    func set(on: Bool) { rows.forEach { $0.setDimmed(!on) } }
}

/// One colour per section (Pokémon type colours, as Apple's system colours) for its icon tile, like System Settings. The
/// controls themselves all share one tint (Pokéball red).
enum Accent {
    static let red = ToggleControl.ballRed     // fire: Movement, and the tint of every control
    static let indigo = NSColor.systemIndigo   // psychic / night: Bedtime
    static let orange = NSColor.systemOrange   // electric: Reactions
    static let blue = NSColor.systemBlue       // water: Speech Bubbles
    static let teal = NSColor.systemTeal       // ice: Focus Timer
    static let pink = NSColor.systemPink       // fairy: Wardrobe
}

/// Plain words for the numbers, so nobody has to know what "pt/s" is.
enum Words {
    static func speed(_ v: Double) -> String { v < 12 ? "Sleepy" : v < 30 ? "Walking" : v < 60 ? "Jogging" : "Zoomies" }
    static func size(_ v: Double) -> String { v < 24 ? "Tiny" : v < 40 ? "Small" : v < 64 ? "Medium" : v < 100 ? "Big" : "Huge" }
    static func wiggle(_ v: Double) -> String { v < 0.6 ? "Slow-mo" : v < 1.4 ? "Normal" : "Hyper" }
    static func nudge(_ v: Double, _ neg: String, _ pos: String) -> String {
        let n = Int(v.rounded()); return n == 0 ? "Default" : "\(abs(n)) pt \(n < 0 ? neg : pos)"
    }
}

extension AppDelegate {
    /// What the sprite is doing right now, in words (the hero card shows it).
    func statusText() -> String {
        if !enabled { return "Resting in its pokéball" }
        if meeting { return "Hiding in a meeting" }
        switch walker.claude {
        case .working: return "Claude is working…"
        case .waiting: return "Claude needs you!"
        case .done: return "Claude is done!"
        case .none: break
        }
        if focusPhase == .focusing { return "Focus: \(focusRemainingText())" }
        if walker.asleep { return focusPhase == .breaking ? "Break: \(focusRemainingText())" : forcedNap ? "Taking a nap" : "Sleeping" }
        if let u = upcoming, u.start > Date() {
            let m = Int((u.start.timeIntervalSinceNow / 60).rounded(.up))
            return "\(u.title) in \(m) min"
        }
        if walker.musicOn { return "Dancing to your music" }
        if offline && reactOffline { return "No internet connection" }
        return walker.wander ? "Strolling around" : "Walking the menu bar"
    }

    /// The coloured dot beside the status line, and whether it pulses.
    func statusDot() -> (NSColor, Bool) {
        if !enabled || meeting { return (.systemGray, false) }
        switch walker.claude {
        case .working: return (Accent.red.blended(withFraction: 0.35, of: .systemOrange) ?? .systemOrange, true)
        case .waiting: return (.systemOrange, true)
        case .done: return (.systemGreen, false)
        case .none: break
        }
        if focusPhase == .focusing { return (Accent.teal, true) }
        if walker.asleep { return (Accent.indigo, false) }
        if let u = upcoming, u.start > Date() { return (.systemYellow, true) }
        if walker.musicOn { return (Accent.blue, true) }
        if offline && reactOffline { return (.systemOrange, false) }
        return (.systemGreen, false)
    }

    func buildMenu(_ menu: NSMenu) {
        walker.flushStats()
        menu.removeAllItems()
        spriteRows = [:]
        franchiseItems = []
        let groups = spriteGroups()
        let files = groups.flatMap(\.files)
        let spriteWidth = max(240, files.map { SpriteRowView.preferredWidth(for: $0.deletingPathExtension().lastPathComponent) }.max() ?? 0)
        let width: CGFloat = max(330, spriteWidth)

        func addView(_ view: NSView) { let i = NSMenuItem(); i.view = view; menu.addItem(i) }
        @discardableResult
        func addAction(_ title: String, symbol: String? = nil, _ sel: Selector, key: String = "") -> NSMenuItem {
            let i = menu.addItem(withTitle: title, action: sel, keyEquivalent: key)
            i.target = self
            if let symbol { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            return i
        }
        @discardableResult
        func addSwitch(_ title: String, _ hint: String? = nil, _ on: Bool, _ change: @escaping (Bool) -> Void) -> SwitchRowView {
            let row = SwitchRowView(title: title, subtitle: hint, on: on, width: width)
            row.onChange = change
            addView(row)
            return row
        }
        @discardableResult
        func addSlider(_ title: String, low: String, high: String, range: ClosedRange<Double>, value: Double,
                       format: @escaping (Double) -> String, onLive: ((Double) -> Void)? = nil, _ commit: @escaping (Double) -> Void) -> SliderRowView {
            let row = SliderRowView(title: title, low: low, high: high, range: range, value: value, width: width, format: format, onLive: onLive, onCommit: commit)
            addView(row)
            return row
        }
        func addHeader(_ title: String) {
            menu.addItem(.separator())
            if #available(macOS 14, *) { menu.addItem(.sectionHeader(title: title)) } else {
                let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                i.isEnabled = false
                i.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor])
                menu.addItem(i)
            }
        }

        // 1. The hero card: who, what they are doing, and the one big switch.
        let current = spritePath.map { URL(fileURLWithPath: $0) }
        let dot = statusDot()
        let hero = HeroView(width: width, name: current?.deletingPathExtension().lastPathComponent ?? "No sprite yet",
                            status: statusText(), statusColor: dot.0, pulsing: dot.1, preview: current.flatMap { previewImage(for: $0) }, on: enabled)
        hero.onToggle = { [weak self, weak hero] on in
            self?.setEnabled(on)
            if let self { let d = self.statusDot(); hero?.setStatus(self.statusText(), color: d.0, pulsing: d.1) }
        }
        addView(hero)

        // 2. The two things people actually want to change, always in view.
        addSlider("Speed", low: "tortoise.fill", high: "hare.fill", range: speedRange, value: Double(walker.speed),
                  format: { Words.speed($0) }) { [weak self] v in self?.setSpeed(v) }
        addSlider("Size", low: "textformat.size.smaller", high: "textformat.size.larger", range: sizeRange, value: Double(spriteHeight),
                  format: { Words.size($0) }) { [weak self] v in self?.setSize(v) }

        // The Focus timer: one tap. Its line says what will happen, then how long is left.
        let focusRow = addSwitch("Focus timer", focusSubtitle(), focusPhase != .idle) { _ in }
        focusRow.onChange = { [weak self, weak focusRow] on in
            guard let self else { return }
            if on { self.startFocus() } else { self.stopFocus() }
            focusRow?.setOn(self.focusPhase != .idle)
            focusRow?.setSubtitle(self.focusSubtitle())
        }

        // 3. Pick a buddy. Submenus are built up front (a submenu isn't rebuilt within one menu session); rows load their
        // previews only when drawn, so franchises you never open cost nothing.
        addHeader("Pick Your Buddy")
        if files.isEmpty {
            addView(HintRowView(text: "No buddies yet! Drop a GIF onto the pokéball up top, or tap “Add Your Own GIF” below.", width: width))
        }
        for g in groups {
            let sub = NSMenu(title: g.name)
            for f in g.files {
                let row = NSMenuItem()
                let view = SpriteRowView(name: f.deletingPathExtension().lastPathComponent, width: spriteWidth,
                                         preview: { previewImage(for: f) }, checked: f.path == spritePath) { [weak self] in self?.useSprite(f.path) }
                row.view = view
                spriteRows[f.path] = view
                sub.addItem(row)
            }
            let item = NSMenuItem(title: g.name, action: nil, keyEquivalent: "")
            item.submenu = sub
            item.state = g.files.contains { $0.path == spritePath } ? .on : .off   // marks the franchise of the active sprite
            menu.addItem(item)
            franchiseItems.append((item, g.files))
        }
        prunePreviews(keeping: files)
        addAction("Add Your Own GIF…", symbol: "plus.circle", #selector(addSprites))
        addAction("Open Sprites Folder", symbol: "folder", #selector(openFolder))

        // 4. Everything else, in four sections that start folded so the menu stays calm. Each row says in one line what it does.
        func group(_ title: String, symbol: String, hint: String, color: NSColor, _ build: () -> Void) {
            menu.addItem(.separator())
            let collapsed = collapsedGroups.contains(title)
            let header = GroupHeaderView(title: title, symbol: symbol, hint: hint, accent: color, collapsed: collapsed, width: width)
            addView(header)
            let first = menu.items.count
            build()
            let items = Array(menu.items[first...])
            items.forEach { $0.isHidden = collapsed }
            header.onToggle = { [weak self, weak header] c in
                guard let self else { return }
                let before = header?.window?.frame.height
                items.forEach { $0.isHidden = c }
                if c { self.collapsedGroups.insert(title) } else { self.collapsedGroups.remove(title) }
                self.defaults.set(Array(self.collapsedGroups), forKey: "collapsed")
                // Hiding items while the menu is open normally resizes it in place. If it didn't, close and reopen the menu so
                // it is rebuilt with the new state.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self, let before, let after = header?.window?.frame.height, abs(after - before) < 1 else { return }
                    self.reopenMenu()
                }
            }
        }

        group("Movement", symbol: "figure.walk", hint: "Wiggle, height, direction, roaming", color: Accent.red) {
            addSlider("Wiggle speed", low: "tortoise.fill", high: "hare.fill", range: animationRange, value: animationRate,
                      format: { Words.wiggle($0) }) { [weak self] v in self?.setAnimation(v) }
            addSlider("Stand higher or lower", low: "arrow.down", high: "arrow.up", range: offsetRange, value: Double(spriteOffset),
                      format: { Words.nudge($0, "lower", "higher") }) { [weak self] v in self?.setOffset(v) }
            addSwitch("Face the other way", "Use this if your buddy walks backwards", walker.flipped) { [weak self] on in self?.setFlip(on) }
            addSwitch("Roam around", "Wanders with random stops and turns", walker.wander) { [weak self] on in self?.setWander(on) }
        }

        group("Bedtime", symbol: "moon.zzz.fill", hint: "When it sleeps, and how", color: Accent.indigo) {
            let sleepRows = DimGroup()
            addSwitch("Sleep at night", "Sleeps between bedtime and wake-up", napEnabled) { [weak self] on in
                self?.setNapEnabled(on); sleepRows.set(on: on)
            }
            sleepRows.rows.append(addSlider("Goes to bed at", low: "moon.fill", high: "sun.max.fill", range: napTimeRange, value: napStart,
                      format: { AppDelegate.clockString(($0 * 2).rounded() / 2) }) { [weak self] v in self?.setNapTimes(start: (v * 2).rounded() / 2, end: nil) })
            sleepRows.rows.append(addSlider("Wakes up at", low: "moon.fill", high: "sun.max.fill", range: napTimeRange, value: napEnd,
                      format: { AppDelegate.clockString(($0 * 2).rounded() / 2) }) { [weak self] v in self?.setNapTimes(start: nil, end: (v * 2).rounded() / 2) })
            sleepRows.rows.append(addSlider("How low it lies", low: "arrow.up.to.line", high: "arrow.down.to.line", range: napDipRange, value: Double(walker.napDip),
                      format: { "\(Int($0.rounded())) pt" }) { [weak self] v in self?.setNapDip(v) })
            sleepRows.set(on: napEnabled)
            if walker.asleep || enabled {
                addSwitch("Nap now", "Puts your buddy to sleep right away", walker.asleep) { [weak self] on in if on { self?.takeNap() } else { self?.wakeSprite() } }
            }
        }

        group("Focus Timer", symbol: "timer", hint: "Work, then a break", color: Accent.teal) {
            addSlider("Focus for", low: "minus", high: "plus", range: 5...90, value: focusMinutes,
                      format: { "\(Int((($0 / 5).rounded()) * 5)) min" }) { [weak self] v in self?.setFocusLength((v / 5).rounded() * 5) }
            addSlider("Break for", low: "minus", high: "plus", range: 0...30, value: breakMinutes,
                      format: { $0.rounded() == 0 ? "No break" : "\(Int($0.rounded())) min" }) { [weak self] v in self?.setBreakLength(v.rounded()) }
            addSwitch("Nap during breaks", "Your buddy sleeps until it's over", focusNap) { [weak self] on in self?.setFocusNap(on) }
            addView(HintRowView(text: "While you focus your buddy hurries along with an hourglass. Start it from the Focus timer switch above.", width: width))
        }

        group("Reactions", symbol: "sparkles", hint: "What it does when things happen", color: Accent.orange) {
            addSwitch("Claude Code", "Follows what Claude Code is doing", reactClaude) { [weak self] on in self?.setReactClaude(on) }
            addSwitch("Meeting mode", "Hides while your camera or mic is on", reactMeeting) { [weak self] on in self?.setReactMeeting(on) }
            addSwitch("Dance to music", "Jiggles when Spotify or Music plays", reactMusic) { [weak self] on in self?.setReactMusic(on) }
            addSwitch("Battery & charger", "Slows when low, hearts when plugged in", reactBattery) { [weak self] on in self?.setReactBattery(on) }
            addSwitch("Sleep when locked", "Dozes off while your Mac is locked", reactLock) { [weak self] on in self?.setReactLock(on) }
            addSwitch("Curious about new apps", "Asks “?” about apps it hasn't seen", reactCurious) { [weak self] on in self?.setReactCurious(on) }
            addSwitch("Offline buddy", "Looks worried when the internet drops", reactOffline) { [weak self] on in self?.setReactOffline(on) }
            let leadRows = DimGroup()
            let calRow = addSwitch("Calendar heads-up", "Says “!” before your next event", reactCalendar) { _ in }
            calRow.onChange = { [weak self, weak calRow] on in self?.setReactCalendar(on, row: calRow); leadRows.set(on: on) }
            leadRows.rows.append(addSlider("Heads-up time", low: "clock", high: "clock.badge", range: 1...15, value: calendarLeadMinutes,
                      format: { "\(Int($0.rounded())) min before" }) { [weak self] v in self?.setCalendarLead(v.rounded()) })
            leadRows.set(on: reactCalendar)
        }

        group("Wardrobe", symbol: "tshirt.fill", hint: "A different buddy for each app", color: Accent.pink) {
            addSwitch("Match buddy to app", "Swaps buddies when you switch apps", wardrobeOn) { [weak self] on in self?.setWardrobe(on) }
            let buddy = spriteName(spritePath)
            if let app = menuTargetApp {
                let paired = pairings[app.id] == spritePath && spritePath != nil
                let i = addAction(paired ? "Unpair \(buddy) from \(app.name)" : "Pair \(buddy) with \(app.name)", #selector(togglePair))
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) {
                    let icon = NSWorkspace.shared.icon(forFile: url.path)
                    icon.size = NSSize(width: 16, height: 16)
                    i.image = icon
                }
            }
            let list = pairings.filter { FileManager.default.fileExists(atPath: $0.value) }.sorted { appName($0.key) < appName($1.key) }
            if list.isEmpty {
                addView(HintRowView(text: "Open an app, then pair your current buddy with it here. Every other app gets your usual buddy.", width: width))
            } else {
                let sub = NSMenu(title: "Pairings")
                for (id, path) in list {
                    let it = NSMenuItem(title: "\(appName(id)) → \(spriteName(path))", action: #selector(removePairing(_:)), keyEquivalent: "")
                    it.target = self
                    it.representedObject = id
                    it.toolTip = "Click to remove this pairing"
                    sub.addItem(it)
                }
                sub.addItem(.separator())
                let clear = sub.addItem(withTitle: "Clear All Pairings", action: #selector(clearPairings), keyEquivalent: "")
                clear.target = self
                let item = NSMenuItem(title: "Pairings (\(list.count))", action: nil, keyEquivalent: "")
                item.submenu = sub
                menu.addItem(item)
            }
        }

        group("Speech Bubbles", symbol: "text.bubble.fill", hint: "Where the little bubbles appear", color: Accent.blue) {
            addSlider("Bubble: left / right", low: "arrow.left", high: "arrow.right", range: bubbleOffsetRange, value: Double(walker.bubbleDX),
                      format: { Words.nudge($0, "left", "right") },
                      onLive: { [weak self] v in self?.walker.bubbleDX = CGFloat(v.rounded()); self?.walker.bubblesMoved() }) { [weak self] v in
                self?.defaults.set(v.rounded(), forKey: "bubbleX") }
            addSlider("Bubble: up / down", low: "arrow.down", high: "arrow.up", range: bubbleOffsetRange, value: Double(walker.bubbleDY),
                      format: { Words.nudge($0, "down", "up") },
                      onLive: { [weak self] v in self?.walker.bubbleDY = CGFloat(v.rounded()); self?.walker.bubblesMoved() }) { [weak self] v in
                self?.defaults.set(v.rounded(), forKey: "bubbleY") }
            addView(HintRowView(text: "Drag a slider and a sample bubble shows up so you can line it up.", width: width))
        }

        // 5. Footer.
        menu.addItem(.separator())
        let stats = menu.addItem(withTitle: statsText(total: files.count, files: files), action: nil, keyEquivalent: "")
        stats.isEnabled = false
        stats.image = pokeballIcon(side: 14)
        let login = addSwitch("Start at login", "Opens WindowWalker when you log in", SMAppService.mainApp.status == .enabled) { _ in }
        login.onChange = { [weak self, weak login] on in
            if (SMAppService.mainApp.status == .enabled) != on { self?.toggleLogin() }
            login?.setOn(SMAppService.mainApp.status == .enabled)   // show what really happened (approval, errors)
        }
        addAction("Reset All Settings…", symbol: "arrow.counterclockwise", #selector(resetSettings))
        addAction("About WindowWalker", symbol: "info.circle", #selector(showAbout))
        addAction("Quit WindowWalker", #selector(NSApplication.terminate(_:)), key: "q").target = nil
    }
}

/// A short helper line (empty states, tips) between rows.
final class HintRowView: NSView {
    init(text: String, width: CGFloat) {
        let inset: CGFloat = 16
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11.5)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = width - 2 * inset
        let h = ceil(label.sizeThatFits(NSSize(width: width - 2 * inset, height: .greatestFiniteMagnitude)).height) + 12
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: h))
        autoresizingMask = [.width]
        label.frame = NSRect(x: inset, y: 6, width: width - 2 * inset, height: h - 12)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}
