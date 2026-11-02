import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var walker: Walker!
    var observing = false
    var statusItem: NSStatusItem!
    let defaults = UserDefaults.standard
    var spritePath: String?
    var termSource: DispatchSourceSignal?
    var napEnabled = true
    var napStart = 0.0      // bedtime, hours since midnight (default midnight)
    var napEnd = 6.0        // wake time (default 6 am); may be earlier than bedtime (e.g. 22:00 to 7:00)
    var nightTimer: DispatchSourceTimer?
    var menuOpen = false
    var collapsedGroups = Set<String>()
    let reactions = Reactions()
    var reactMusic = true, reactBattery = true, reactLock = true, reactCurious = true   // "Reactions" switches
    var reactClaude = true

    // Claude Code: hooks call windowwalker://claude/<state>?session=<id>. Sessions are tracked separately so several can
    // run at once: any waiting > any working > any just-finished.
    struct ClaudeSession { var state: Walker.ClaudeMood; var at: Date; var tracked = false }   // tracked: backed by Claude's own registry, ends when it says so
    var claudeSessions: [String: ClaudeSession] = [:]
    lazy var claudeWatcher: ClaudeWatcher = {
        var dir = NSHomeDirectory() + "/.claude/sessions"
        #if SELFTEST
        if let d = ProcessInfo.processInfo.environment["WW_CLAUDE_SESSIONS_DIR"] { dir = d }
        #endif
        let w = ClaudeWatcher(dir: dir)
        w.onUpdate = { [weak self] sid, status, previous, initial in
            switch status {
            case "busy": self?.handleClaude("working", session: sid, tracked: true)
            case "waiting": self?.handleClaude("waiting", session: sid, tracked: true)
            case nil: self?.handleClaude("end", session: sid)
            default:   // idle: a turn that was under way has finished
                if !initial, previous == "busy" || previous == "waiting" { self?.handleClaude("done", session: sid) } else { self?.handleClaude("end", session: sid) }
            }
        }
        return w
    }()
    var claudeTimer: DispatchSourceTimer?
    var claudeWorkingTTL: TimeInterval = 150    // no event for this long while "working" (e.g. Ctrl-C sends no Stop): give up
    var claudeWaitingTTL: TimeInterval = 900
    var locked = false                // the screen is locked: the sprite sleeps (when Sleep on Lock is on)
    var powerInfo: PowerInfo?
    var iconState = BallState.closed
    #if SELFTEST
    var selfTestSource: DispatchSourceSignal?
    #endif
    var lastCurious = Date.distantPast
    var spriteRows: [String: SpriteRowView] = [:]   // live rows of the open menu, so a pick can move the marker
    var franchiseItems: [(item: NSMenuItem, files: [URL])] = []
    var forcedNap = false   // "Take a Nap": sleeps until Wake Up, whatever the time

    func isFlipped(_ path: String?) -> Bool {
        guard let path else { return false }
        return (defaults.dictionary(forKey: "flips") as? [String: Bool])?[path] ?? false
    }
    var enabled = true
    var scale = NSScreen.screens.first?.backingScaleFactor ?? 2

    /// A franchise: a sub-folder of the sprites folder. GIFs sitting loose in the folder go under "Other".
    struct SpriteGroup { let name: String; let files: [URL] }

    func spriteGroups() -> [SpriteGroup] {
        let fm = FileManager.default
        func byName(_ a: URL, _ b: URL) -> Bool { a.lastPathComponent.localizedCaseInsensitiveCompare(b.lastPathComponent) == .orderedAscending }
        func gifs(in dir: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .filter(isSpriteFile).sorted(by: byName)
        }
        let root = URL(fileURLWithPath: spritesDir)
        let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        var groups = entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted(by: byName)
            .map { SpriteGroup(name: $0.lastPathComponent, files: gifs(in: $0)) }
            .filter { !$0.files.isEmpty }
        let loose = gifs(in: root)
        if !loose.isEmpty { groups.append(SpriteGroup(name: "Other", files: loose)) }
        return groups
    }

    func spriteFiles() -> [URL] { spriteGroups().flatMap(\.files) }

    /// Re-decodes the current sprite (size or display scale changed).
    func reloadSprite() {
        walker.setSprite(spritePath.flatMap { loadSprite(path: $0, scale: scale) } ?? fallbackSprite(scale: scale))
    }

    /// The sprite is decoded for one backing scale, so redo it if the primary display's scale changed.
    func syncScale() {
        let s = NSScreen.screens.first?.backingScaleFactor ?? 2
        guard s != scale else { return }
        scale = s
        reloadSprite()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(atPath: spritesDir, withIntermediateDirectories: true)
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        let speed = CGFloat(defaults.object(forKey: "speed") as? Double ?? 20)
        spriteHeight = CGFloat(defaults.object(forKey: "size") as? Double ?? 48)

        animationRate = defaults.object(forKey: "animation") as? Double ?? 1
        spriteOffset = CGFloat(defaults.object(forKey: "offset") as? Double ?? 0)

        let candidates = [
            CommandLine.arguments.dropFirst().first,
            defaults.string(forKey: "sprite"),
            spriteFiles().first?.path,
            Bundle.main.path(forResource: "sprite", ofType: "gif"),
        ].compactMap { $0 }
        var sprite: Sprite?
        for c in candidates { if let sp = loadSprite(path: c, scale: scale) { sprite = sp; spritePath = c; break } }
        walker = Walker(sprite: sprite ?? fallbackSprite(scale: scale), speed: speed)
        walker.flipped = isFlipped(spritePath)
        walker.wander = defaults.bool(forKey: "wander")
        napEnabled = defaults.object(forKey: "nap") as? Bool ?? true
        walker.napDip = CGFloat(defaults.object(forKey: "napDip") as? Double ?? 2)
        napStart = defaults.object(forKey: "napStart") as? Double ?? 0
        napEnd = defaults.object(forKey: "napEnd") as? Double ?? 6
        collapsedGroups = Set(defaults.stringArray(forKey: "collapsed") ?? [])
        reactMusic = defaults.object(forKey: "reactMusic") as? Bool ?? true
        reactBattery = defaults.object(forKey: "reactBattery") as? Bool ?? true
        reactLock = defaults.object(forKey: "reactLock") as? Bool ?? true
        reactCurious = defaults.object(forKey: "reactCurious") as? Bool ?? true
        reactClaude = defaults.object(forKey: "reactClaude") as? Bool ?? true
        walker.onClaudeDone = { [weak self] in
            self?.claudeSessions = self?.claudeSessions.filter { $0.value.state != .done } ?? [:]
            self?.recomputeClaude(replayDone: false)
        }
        walker.onNapChange = { [weak self] _ in self?.updateIcon() }
        reactions.onMusic = { [weak self] on in self?.walker.setMusic(on); self?.refresh() }
        reactions.onPower = { [weak self] info, initial in self?.handlePower(info, initial: initial) }
        reactions.onLock = { [weak self] on in self?.locked = on; self?.updateNight() }
        walker.bubbleDX = CGFloat(defaults.double(forKey: "bubbleX"))
        walker.bubbleDY = CGFloat(defaults.double(forKey: "bubbleY"))
        walker.onWalked = { [weak self] pts in self?.addWalked(pts) }
        if let spritePath { markSeen(spritePath) }

        // Flush the walk stats on quit, including a plain `kill` (build.sh --install uses pkill).
        signal(SIGTERM, SIG_IGN)
        termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource?.setEventHandler { NSApp.terminate(nil) }
        termSource?.resume()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateIcon()
        statusItem.button?.toolTip = "WindowWalker"
        statusItem.button?.appearsDisabled = !enabled
        if let button = statusItem.button {   // drop GIFs on the pokeball to add them
            let drop = DropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onDrop = { [weak self] urls in self?.importGIFs(urls) }
            button.addSubview(drop)
        }
        let menu = NSMenu()
        menu.delegate = self      // contents are built lazily when opened
        statusItem.menu = menu

        if enabled { start(animated: true) }
        #if SELFTEST
        installSelfTest()
        #endif
    }

    func applicationWillTerminate(_ n: Notification) { walker.flushStats() }

    /// Where the menu bar pokeball is (screen coordinates), or nil if it isn't laid out on the primary screen yet.
    func ballPoint() -> NSPoint? {
        guard let f = statusItem?.button?.window?.frame, f.width > 0, let screen = NSScreen.screens.first,
              f.midX > screen.frame.minX, f.midX < screen.frame.maxX, f.midY > screen.frame.maxY - 60 else { return nil }
        return NSPoint(x: f.midX, y: f.midY)
    }

    func start(animated: Bool = false) {
        if !observing {
            observing = true
            let ws = NSWorkspace.shared.notificationCenter
            for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.screensDidWakeNotification] {
                ws.addObserver(self, selector: #selector(environmentChanged), name: n, object: nil)
            }
            ws.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                                   name: .NSSystemClockDidChange, object: nil)   // clock / DST changes: re-arm bedtime
            NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                                   name: .NSSystemTimeZoneDidChange, object: nil)
        }
        configureReactions()
        if reactClaude { claudeWatcher.start() }
        syncScale()
        updateNight()
        scheduleNightTimer()
        refresh()
        updateIcon()
        if animated, let p = ballPoint() {   // thrown out of the pokeball, then happy to be out
            walker.release(from: p)
            walker.emote(Bubble.heartArt, delay: 0.55)
        }
    }

    /// Off means nothing is listening or running.
    func stop() {
        nightTimer?.cancel()
        nightTimer = nil
        reactions.stop()
        claudeWatcher.stop()
        claudeSessions = [:]
        claudeTimer?.cancel(); claudeTimer = nil
        walker.setClaude(.none)
        locked = false
        powerInfo = nil
        walker.speedFactor = 1
        if observing {
            observing = false
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            NotificationCenter.default.removeObserver(self)
        }
        if let p = ballPoint() { walker.recall(to: p) } else { walker.hide() }   // back into the pokeball
    }

    /// Bedtime is checked on the usual notifications and by one one-shot wall-clock timer aimed at the next bedtime / wake
    /// time (see `scheduleNightTimer`); there is no polling.
    func updateNight() { walker.setNight(walker.claude != .none ? false : (forcedNap || isNightNow || (reactLock && locked))) }   // Claude wakes it

    var isNightNow: Bool {
        guard napEnabled, napStart != napEnd else { return false }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let t = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        return napStart < napEnd ? (t >= napStart && t < napEnd) : (t >= napStart || t < napEnd)
    }

    /// Arms a single timer for the next time the sleeping window opens or closes (at most twice a day, nothing in
    /// between), so bedtime happens on time even if no notification arrives. Re-armed when it fires, when the
    /// settings change, and on clock / time zone changes.
    func scheduleNightTimer() {
        nightTimer?.cancel()
        nightTimer = nil
        guard observing, napEnabled, napStart != napEnd else { return }
        let cal = Calendar.current
        let next = [napStart, napEnd].compactMap { h -> Date? in
            cal.nextDate(after: Date(), matching: DateComponents(hour: Int(h), minute: Int((h * 60).rounded()) % 60, second: 0), matchingPolicy: .nextTime)
        }.min()
        guard let next else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + max(next.timeIntervalSinceNow, 1), leeway: .seconds(2))
        timer.setEventHandler { [weak self] in self?.updateNight(); self?.scheduleNightTimer() }
        timer.resume()
        nightTimer = timer
    }

    /// "10:30 PM" for 22.5.
    static func clockString(_ hours: Double) -> String {
        let m = Int((hours * 60).rounded()) % (24 * 60), h = m / 60
        return String(format: "%d:%02d %@", h % 12 == 0 ? 12 : h % 12, m % 60, h < 12 ? "AM" : "PM")
    }

    func refresh() { if enabled { walker.layout() } }

    /// Fullscreen transitions animate, so re-check once they've settled.
    @objc func environmentChanged() {
        walker.flushStats()   // keeps the walk total current without a timer
        syncScale()
        updateNight()
        scheduleNightTimer()   // also covers clock / time zone changes
        if reactClaude { claudeWatcher.scan() }   // drops a crashed session's stale registry file
        refresh()
        for d in [0.4, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.refresh() } }
    }

    // MARK: Menu

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        spriteRows = [:]
        franchiseItems = []
        // Free the slider rows and franchise submenus with their sprite rows (plain items stay: their actions fire after close).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard self?.menuOpen == false else { return }   // reopened meanwhile: those items are live
            for item in menu.items where item.view is SliderRowView || item.view is SwitchRowView || item.view is GroupHeaderView || item.submenu != nil { menu.removeItem(item) }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        if reactClaude { claudeWatcher.scan() }   // belt and braces: be sure the sprite shows Claude's real state
        walker.notice()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        walker.flushStats()
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ sel: Selector, on: Bool = false, key: String = "") -> NSMenuItem {
            let i = menu.addItem(withTitle: title, action: sel, keyEquivalent: key)
            i.target = self; i.state = on ? .on : .off
            return i
        }
        func addView(_ view: NSView) { let i = NSMenuItem(); i.view = view; menu.addItem(i) }
        /// A switch row: flips in place and leaves the menu open.
        @discardableResult
        func addSwitch(_ title: String, _ on: Bool, _ change: @escaping (Bool) -> Void) -> SwitchRowView {
            let row = SwitchRowView(title: title, on: on, width: width)
            row.onChange = change
            addView(row)
            return row
        }
        func addHeader(_ title: String) {
            menu.addItem(.separator())
            if #available(macOS 14, *) {
                menu.addItem(.sectionHeader(title: title))
            } else {
                let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                i.isEnabled = false
                i.attributedTitle = NSAttributedString(string: title, attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ])
                menu.addItem(i)
            }
        }

        spriteRows = [:]
        franchiseItems = []
        let groups = spriteGroups()
        let files = groups.flatMap(\.files)
        let width = max(240, files.map { SpriteRowView.preferredWidth(for: $0.deletingPathExtension().lastPathComponent) }.max() ?? 0)

        // 1. Enabled
        addSwitch("Enabled", enabled) { [weak self] on in self?.setEnabled(on) }

        // 2. Sprites: one submenu per franchise, built up front (a submenu isn't rebuilt within one menu session).
        // Rows load their previews only when drawn, so unopened franchises cost nothing.
        addHeader("Pokédex")
        if files.isEmpty { menu.addItem(withTitle: "No GIFs yet", action: nil, keyEquivalent: "").isEnabled = false }
        for g in groups {
            let sub = NSMenu(title: g.name)
            for f in g.files {
                let row = NSMenuItem()
                let view = SpriteRowView(name: f.deletingPathExtension().lastPathComponent, width: width,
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
        add("Add GIF…", #selector(addSprites))
        add("Open Sprites Folder", #selector(openFolder))

        // 3. Settings, grouped by what they do. Each group has a clickable header that folds it away (state is remembered).
        func group(_ title: String, _ build: () -> Void) {
            menu.addItem(.separator())
            let collapsed = collapsedGroups.contains(title)
            let header = GroupHeaderView(title: title, collapsed: collapsed, width: width)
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
                // Hiding items while the menu is open normally resizes it in place. If it didn't, close and reopen the
                // menu so it is rebuilt with the new state (rebuilt on open from `collapsedGroups`).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self, let before, let after = header?.window?.frame.height, abs(after - before) < 1 else { return }
                    self.reopenMenu()
                }
            }
        }
        func clock(_ title: String, _ value: Double, _ set: @escaping (Double) -> Void) {
            addView(SliderRowView(title: title, low: "moon.fill", high: "sun.max.fill", range: napTimeRange, value: value, width: width,
                                  format: { AppDelegate.clockString(($0 * 2).rounded() / 2) }) { v in set(v) })
        }

        group("General") {
            addView(SliderRowView(title: "Speed", low: "tortoise.fill", high: "hare.fill", range: speedRange,
                                  value: Double(walker.speed), width: width,
                                  format: { "\(Int($0)) pt/s" }) { [weak self] v in self?.setSpeed(v) })
            addView(SliderRowView(title: "Animation", low: "gauge.with.dots.needle.0percent", high: "gauge.with.dots.needle.100percent", range: animationRange,
                                  value: animationRate, width: width,
                                  format: { String(format: "%.2f×", ($0 * 20).rounded() / 20) }) { [weak self] v in self?.setAnimation(v) })
            addView(SliderRowView(title: "Size", low: "textformat.size.smaller", high: "textformat.size.larger", range: sizeRange,
                                  value: Double(spriteHeight), width: width,
                                  format: { "\(Int($0)) pt" }) { [weak self] v in self?.setSize(v) })
            addView(SliderRowView(title: "Height", low: "arrow.down", high: "arrow.up", range: offsetRange,
                                  value: Double(spriteOffset), width: width,
                                  format: { String(format: "%+d pt", Int($0.rounded())) }) { [weak self] v in self?.setOffset(v) })
            addSwitch("Flip Direction", walker.flipped) { [weak self] on in self?.setFlip(on) }
        }

        group("Wandering") {
            addSwitch("Wander", walker.wander) { [weak self] on in self?.setWander(on) }
        }

        group("Sleeping") {
            addSwitch("Sleep at Night", napEnabled) { [weak self] on in self?.setNapEnabled(on) }
            clock("Bedtime", napStart) { [weak self] v in self?.setNapTimes(start: (v * 2).rounded() / 2, end: nil) }
            clock("Wake Time", napEnd) { [weak self] v in self?.setNapTimes(start: nil, end: (v * 2).rounded() / 2) }
            addView(SliderRowView(title: "Sleep Depth", low: "arrow.up.to.line", high: "arrow.down.to.line", range: napDipRange,
                                  value: Double(walker.napDip), width: width,
                                  format: { "\(Int($0.rounded())) pt" }) { [weak self] v in self?.setNapDip(v) })
            if walker.asleep || enabled { addSwitch("Napping", walker.asleep) { [weak self] on in if on { self?.takeNap() } else { self?.wakeSprite() } } }
        }

        group("Reactions") {   // each can be turned off
            addSwitch("Claude Code", reactClaude) { [weak self] on in self?.setReactClaude(on) }
            addSwitch("Dance to Music", reactMusic) { [weak self] on in self?.setReactMusic(on) }
            addSwitch("Battery & Charger", reactBattery) { [weak self] on in self?.setReactBattery(on) }
            addSwitch("Sleep on Lock", reactLock) { [weak self] on in self?.setReactLock(on) }
            addSwitch("Curious Bubbles", reactCurious) { [weak self] on in self?.setReactCurious(on) }
        }

        group("Speech Bubbles") {   // dragging either slider shows a sample "!" on the sprite to check against
            addView(SliderRowView(title: "Horizontal", low: "arrow.left", high: "arrow.right", range: bubbleOffsetRange,
                                  value: Double(walker.bubbleDX), width: width,
                                  format: { String(format: "%+d pt", Int($0.rounded())) },
                                  onLive: { [weak self] v in self?.walker.bubbleDX = CGFloat(v.rounded()); self?.walker.bubblesMoved() }) { [weak self] v in
                self?.defaults.set(v.rounded(), forKey: "bubbleX") })
            addView(SliderRowView(title: "Vertical", low: "arrow.down", high: "arrow.up", range: bubbleOffsetRange,
                                  value: Double(walker.bubbleDY), width: width,
                                  format: { String(format: "%+d pt", Int($0.rounded())) },
                                  onLive: { [weak self] v in self?.walker.bubbleDY = CGFloat(v.rounded()); self?.walker.bubblesMoved() }) { [weak self] v in
                self?.defaults.set(v.rounded(), forKey: "bubbleY") })
        }

        // 4. App
        menu.addItem(.separator())
        menu.addItem(withTitle: statsText(total: files.count, files: files), action: nil, keyEquivalent: "").isEnabled = false
        let login = addSwitch("Launch at Login", SMAppService.mainApp.status == .enabled) { _ in }
        login.onChange = { [weak self, weak login] on in
            if (SMAppService.mainApp.status == .enabled) != on { self?.toggleLogin() }
            login?.setOn(SMAppService.mainApp.status == .enabled)   // show what really happened (approval, errors)
        }
        add("About WindowWalker", #selector(showAbout))
        add("Quit WindowWalker", #selector(NSApplication.terminate(_:)), key: "q").target = nil
    }

    /// Closes the status menu and opens it again (rebuilding it).
    func reopenMenu() {
        statusItem.menu?.cancelTracking()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.statusItem.button?.performClick(nil) }
    }

    @objc func showAbout() {
        walker.flushStats()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let credits = NSAttributedString(string: statsText(total: spriteFiles().count, files: spriteFiles()),
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    // MARK: Stats

    /// Adds distance the sprite walked (points) to the lifetime total, in real millimetres on the primary display.
    func addWalked(_ points: CGFloat) {
        guard let screen = NSScreen.screens.first else { return }
        var mmPerPoint: CGFloat = 0.25   // fallback if the display doesn't report its size
        if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
            let m = CGDisplayScreenSize(id).width / screen.frame.width
            if m.isFinite, m > 0 { mmPerPoint = m }
        }
        defaults.set(defaults.double(forKey: "walkedMM") + Double(points * mmPerPoint), forKey: "walkedMM")
    }

    func markSeen(_ path: String) {
        var seen = defaults.stringArray(forKey: "seen") ?? []
        guard !seen.contains(path) else { return }
        seen.append(path)
        defaults.set(seen, forKey: "seen")
    }

    func statsText(total: Int, files: [URL]) -> String {
        let mm = defaults.double(forKey: "walkedMM")
        let dist = mm < 10 ? String(format: "%.0f mm", mm) : mm < 1000 ? String(format: "%.0f cm", mm / 10)
                 : mm < 1_000_000 ? String(format: "%.1f m", mm / 1000) : String(format: "%.2f km", mm / 1_000_000)
        var s = "Walked \(dist)"
        if total > 0 {
            let seen = Set(defaults.stringArray(forKey: "seen") ?? [])
            s += " · Seen \(files.filter { seen.contains($0.path) }.count) of \(total)"
        }
        return s
    }

    /// Daytime: gets up for good. Night: gets up for a stroll, then dozes off again.
    @objc func wakeSprite() {
        forcedNap = false
        if isNightNow { walker.wake() } else { updateNight() }
    }

    @objc func takeNap() {
        forcedNap = true
        updateNight()
    }

    func setNapDip(_ v: Double) {
        walker.napDip = CGFloat(v.rounded())
        defaults.set(v.rounded(), forKey: "napDip")
        walker.restartNap()
    }

    func setEnabled(_ on: Bool) { if on != enabled { toggleEnabled() } }
    func setFlip(_ on: Bool) { if on != walker.flipped { toggleFlip() } }
    func setWander(_ on: Bool) { if on != walker.wander { toggleWander() } }
    func setNapEnabled(_ on: Bool) { if on != napEnabled { toggleNap() } }

    @objc func toggleNap() {
        napEnabled.toggle()
        defaults.set(napEnabled, forKey: "nap")
        updateNight()
        scheduleNightTimer()
    }

    /// Bedtime / wake time changed (slider released): re-evaluate now and re-aim the timer.
    func setNapTimes(start: Double?, end: Double?) {
        if let start { napStart = start; defaults.set(start, forKey: "napStart") }
        if let end { napEnd = end; defaults.set(end, forKey: "napEnd") }
        updateNight()
        scheduleNightTimer()
    }

    @objc func toggleWander() {
        walker.wander.toggle()
        defaults.set(walker.wander, forKey: "wander")
        walker.restartWalk()
        refresh()
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nTry moving WindowWalker into your Applications folder, then try again."
            alert.runModal()
        }
    }

    @objc func toggleEnabled() {
        enabled.toggle()
        defaults.set(enabled, forKey: "enabled")
        statusItem.button?.appearsDisabled = !enabled
        if enabled { start(animated: true) } else {
            stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.updateIcon() }   // the ball closes once the sprite is home
        }
    }

    func setSize(_ v: Double) {
        spriteHeight = CGFloat(v)
        defaults.set(v, forKey: "size")
        reloadSprite()
        refresh()
    }

    func setAnimation(_ v: Double) {
        animationRate = (v * 20).rounded() / 20
        defaults.set(animationRate, forKey: "animation")
        walker.restartFrames()
    }

    func setOffset(_ v: Double) {
        spriteOffset = CGFloat(v.rounded())
        defaults.set(v.rounded(), forKey: "offset")
        refresh()   // moves the window only; the walk keeps running
    }

    func setSpeed(_ v: Double) {
        defaults.set(v, forKey: "speed")
        walker.setSpeed(CGFloat(v))
        refresh()
    }

    func useSprite(_ path: String) {
        guard let sp = loadSprite(path: path, scale: scale) else { return }
        spritePath = path
        markSeen(path)
        defaults.set(path, forKey: "sprite")
        updatePickMarks()
        let apply = { [weak self] in
            guard let self else { return }
            self.walker.flipped = self.isFlipped(path)
            self.walker.setSprite(sp)
            self.refresh()
        }
        if enabled, let ball = ballPoint() { walker.swap(ball: ball, apply: apply) } else { apply() }   // "Go, X!"
    }

    /// Moves the pokeball marker in the open menu to the sprite that was just picked.
    func updatePickMarks() {
        for (path, row) in spriteRows { row.checked = path == spritePath }
        for f in franchiseItems { f.item.state = f.files.contains { $0.path == spritePath } ? .on : .off }
    }

    // MARK: Claude Code

    func handleClaude(_ action: String, session: String, tracked: Bool = false) {
        guard reactClaude, enabled else { return }
        let wasTracked = claudeSessions[session]?.tracked ?? false
        switch action {
        case "working": claudeSessions[session] = ClaudeSession(state: .working, at: Date(), tracked: tracked || wasTracked)
        case "waiting": claudeSessions[session] = ClaudeSession(state: .waiting, at: Date(), tracked: tracked || wasTracked)
        case "done":
            if let s = claudeSessions[session], s.state == .done, Date().timeIntervalSince(s.at) < 3 { return }   // the registry and a hook both say so
            claudeSessions[session] = ClaudeSession(state: .done, at: Date())
        case "start", "end": claudeSessions[session] = nil
        case "reset": claudeSessions = [:]
        default: return
        }
        recomputeClaude(replayDone: action == "done")
    }

    /// Combines the sessions into one mood, applies it, and aims the timer at the next expiry.
    func recomputeClaude(replayDone: Bool) {
        let now = Date()
        claudeSessions = claudeSessions.filter { _, s in
            switch s.state {
            case .working: return s.tracked || now.timeIntervalSince(s.at) < claudeWorkingTTL   // tracked ones end when the registry says so
            case .waiting: return s.tracked || now.timeIntervalSince(s.at) < claudeWaitingTTL
            case .done: return true
            case .none: return false
            }
        }
        let states = claudeSessions.values.map(\.state)
        let mood: Walker.ClaudeMood = states.contains(.waiting) ? .waiting : states.contains(.working) ? .working : states.contains(.done) ? .done : .none
        if mood != walker.claude || (mood == .done && replayDone) {
            walker.setClaude(mood)
            updateNight()   // Claude wakes a sleeping sprite; when it is over, bedtime applies again
            refresh()
            updateIcon()
        }
        // One one-shot timer for the earliest working / waiting expiry (a session that dies sends no "end").
        claudeTimer?.cancel(); claudeTimer = nil
        let expiries = claudeSessions.values.compactMap { s -> Date? in
            s.tracked ? nil : s.state == .working ? s.at.addingTimeInterval(claudeWorkingTTL) : s.state == .waiting ? s.at.addingTimeInterval(claudeWaitingTTL) : nil
        }
        // While a registry-backed session is working / waiting, look at the registry again every 12 s: a missed file event
        // (or a crashed process) can then never leave the sprite stuck in the wrong state.
        let active = claudeSessions.values.contains { $0.tracked && ($0.state == .working || $0.state == .waiting) }
        let recheck: Date? = active ? Date().addingTimeInterval(12) : nil
        guard let next = ([expiries.min(), recheck].compactMap { $0 }).min() else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + max(next.timeIntervalSinceNow, 0.2), leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            if self?.reactClaude == true { self?.claudeWatcher.scan() }
            self?.recomputeClaude(replayDone: false)
        }
        timer.resume()
        claudeTimer = timer
    }

    func setReactClaude(_ on: Bool) {
        reactClaude = on
        defaults.set(on, forKey: "reactClaude")
        if on { claudeWatcher.start() } else { claudeWatcher.stop(); claudeSessions = [:]; recomputeClaude(replayDone: false) }
    }

    // MARK: Reactions

    func configureReactions() {
        reactions.configure(music: reactMusic, battery: reactBattery, lock: reactLock)
    }

    /// Battery and charger: a heart when plugged in, a "?" when unplugged, slow and sleepy at 20% or less, quicker while charging.
    func handlePower(_ info: PowerInfo, initial: Bool) {
        let previous = powerInfo
        powerInfo = info
        let factor: CGFloat = (info.plugged && info.charging) ? 1.4 : (!info.plugged && info.percent <= 20) ? 0.5 : 1
        if !initial, let previous {
            if !previous.plugged && info.plugged { walker.emote(Bubble.heartArt) }
            else if previous.plugged && !info.plugged { walker.emote(Bubble.questionArt) }
            else if factor == 0.5 && walker.speedFactor != 0.5 { walker.emote(Bubble.dotsArt) }
        }
        if factor != walker.speedFactor { walker.speedFactor = factor; walker.restartWalk(); refresh() }
    }

    /// An app that has hardly been used before: a "?" (at most one every three minutes).
    @objc func appActivated(_ n: Notification) {
        guard reactCurious, enabled,
              let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return }
        var uses = defaults.dictionary(forKey: "appUses") as? [String: Int] ?? [:]
        let seen = uses[id, default: 0]
        uses[id] = seen + 1
        defaults.set(uses, forKey: "appUses")
        if seen < 3, Date().timeIntervalSince(lastCurious) > 180 {
            lastCurious = Date()
            walker.emote(Bubble.questionArt)
        }
    }

    /// The menu bar ball: open while the sprite is out, closed when it is home or the app is off, with a "z" while it sleeps.
    func updateIcon() {
        let state: BallState = !enabled ? .closed : (walker.asleep ? .asleep : .open)
        iconState = state
        statusItem?.button?.image = pokeballIcon(state: state)
    }

    func setReactMusic(_ on: Bool) { reactMusic = on; defaults.set(on, forKey: "reactMusic"); configureReactions() }
    func setReactBattery(_ on: Bool) {
        reactBattery = on; defaults.set(on, forKey: "reactBattery")
        if !on { powerInfo = nil; if walker.speedFactor != 1 { walker.speedFactor = 1; walker.restartWalk(); refresh() } }
        configureReactions()
    }
    func setReactLock(_ on: Bool) { reactLock = on; defaults.set(on, forKey: "reactLock"); if !on { locked = false }; updateNight(); configureReactions() }
    func setReactCurious(_ on: Bool) { reactCurious = on; defaults.set(on, forKey: "reactCurious") }

    @objc func toggleFlip() {
        guard let path = spritePath else { return }
        var flips = defaults.dictionary(forKey: "flips") as? [String: Bool] ?? [:]
        let on = !(flips[path] ?? false)
        flips[path] = on
        defaults.set(flips, forKey: "flips")
        walker.setFlipped(on)
        refresh()
    }

    @objc func addSprites() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif, .png, .webP]
        panel.allowsMultipleSelection = true
        panel.message = "Choose animated GIF, APNG or WebP images to add to your Pokédex"
        panel.prompt = "Add"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK else { return }
        importGIFs(panel.urls)
    }

    /// Copies sprite images (GIF, APNG, WebP) into the sprites folder (top level, i.e. "Other") and selects the first one.
    func importGIFs(_ urls: [URL]) {
        var first: String?
        for url in urls where isSpriteFile(url) {
            let dest = URL(fileURLWithPath: spritesDir).appendingPathComponent(url.lastPathComponent)
            if url.standardizedFileURL != dest.standardizedFileURL {
                try? FileManager.default.removeItem(at: dest)
                guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { continue }
            }
            if first == nil { first = dest.path }
        }
        if let first { useSprite(first) }
    }

    // MARK: URL scheme (windowwalker://...)

    /// `sprite/<name>` or `sprite/<Franchise>/<name>`, `on` / `off` / `toggle`, `speed/<5-120>`, `size/<16-160>`,
    /// `wander/on|off`, `sleep/on|off` (the "Sleep at Night" setting), `nap` / `wake` (put it to sleep now / wake it).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "windowwalker" {
            let args = url.pathComponents.dropFirst().map { $0 }
            switch (url.host ?? "").lowercased() {
            case "on" where !enabled, "off" where enabled, "toggle": toggleEnabled()
            case "sprite": if let f = spriteMatching(args.joined(separator: "/")) { useSprite(f.path) }
            case "speed": if let v = args.first.flatMap(Double.init) { setSpeed(min(max(v, speedRange.lowerBound), speedRange.upperBound)) }
            case "size": if let v = args.first.flatMap(Double.init) { setSize(min(max(v, sizeRange.lowerBound), sizeRange.upperBound)) }
            case "wander": if let a = args.first?.lowercased(), a == "on" || a == "off", walker.wander != (a == "on") { toggleWander() }
            case "nap" where !walker.asleep: takeNap()
            case "wake" where walker.asleep: wakeSprite()
            case "claude":   // windowwalker://claude/<working|waiting|done|start|end|reset>?session=<id>
                let sid = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "session" }?.value ?? "default"
                handleClaude(args.first?.lowercased() ?? "", session: sid)
            case "sleep": if let a = args.first?.lowercased(), a == "on" || a == "off", napEnabled != (a == "on") { toggleNap() }
            default: break
            }
        }
    }

    /// Finds a sprite by name (case- and accent-insensitive), either "Name" or "Franchise/Name".
    func spriteMatching(_ query: String) -> URL? {
        func key(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let q = key(query)
        let root = URL(fileURLWithPath: spritesDir).path + "/"
        return spriteFiles().first { f in
            let rel = String(f.deletingPathExtension().path.dropFirst(root.count))
            return key(rel) == q || key(f.deletingPathExtension().lastPathComponent) == q
        }
    }

    @objc func openFolder() { NSWorkspace.shared.open(URL(fileURLWithPath: spritesDir)) }
}

/// Transparent view over the status item button that accepts dropped GIFs; clicks go on to the button (which opens the menu).
final class DropView: NSView {
    var onDrop: (([URL]) -> Void)?

    override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { fatalError() }

    private func gifs(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter(isSpriteFile)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { gifs(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { onDrop?(gifs(sender)); return true }
    override func mouseDown(with event: NSEvent) { superview?.mouseDown(with: event) }
}
