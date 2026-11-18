import AppKit
import ServiceManagement

/// The pages of the settings panel. The panel opens on a short **home** screen (who is out, the daily sliders and one big row per
/// topic); a row slides in its page, with a Back bar on top. Every page is built up front when the panel opens (cheap rows, previews
/// load only when drawn) and freed when it closes. Rows keep their plain titles, because the self-test finds the switches by them.
///
/// Pages: Buddy (pick) > Movement & looks, Wardrobe · Reactions > Developer, Media, Mac health, Plug & files, Daily life ·
/// Focus · Bedtime & calendar · Games · App.
extension AppDelegate {
    // MARK: Reactions, grouped (one master switch per group)

    struct ReactionItem {
        let title: String, hint: String
        let get: () -> Bool, set: (Bool) -> Void
        var parent: String? = nil     // dimmed while this other item is off (the album cover under Dance to music)
        var optIn = false             // off until you choose it yourself (it needs folder access): a master switch never turns it on
    }
    struct ReactionGroup {
        let title: String, symbol: String, color: NSColor, blurb: String
        let items: [ReactionItem]
        var onCount: Int { items.filter { $0.get() }.count }
        var summary: String { onCount == 0 ? "All off" : onCount == items.count ? "All on" : "\(onCount) of \(items.count) on" }
    }

    func reactionGroups() -> [ReactionGroup] {
        func aware(_ title: String, _ hint: String, _ key: String, _ get: @escaping () -> Bool, optIn: Bool = false) -> ReactionItem {
            ReactionItem(title: title, hint: hint, get: get, set: { [weak self] on in self?.setAwareness(key, on) }, optIn: optIn)
        }
        return [
            ReactionGroup(title: "Developer", symbol: "terminal", color: .systemPurple,
                          blurb: "For people who live in the terminal and Claude Code.", items: [
                ReactionItem(title: "Claude Code", hint: "Follows what Claude Code is doing", get: { [unowned self] in reactClaude }, set: { [weak self] in self?.setReactClaude($0) }),
                ReactionItem(title: "Build buddy", hint: "Cheers when your builds pass or fail", get: { [unowned self] in reactBuild }, set: { [weak self] in self?.setReactBuild($0) }),
                ReactionItem(title: "Git buddy", hint: "Rocket on push, shake on conflict", get: { [unowned self] in reactGit }, set: { [weak self] in self?.setReactGit($0) }),
                ReactionItem(title: "Long commands", hint: "Rings a bell when a 2+ min command ends", get: { [unowned self] in reactLong }, set: { [weak self] in self?.setReactLong($0) }),
                ReactionItem(title: "Progress trail", hint: "A line along the bar while it works", get: { [unowned self] in reactTrail }, set: { [weak self] in self?.setReactTrail($0) }),
                ReactionItem(title: "Haptic taps", hint: "A tap on your trackpad when Claude needs you", get: { [unowned self] in reactHaptics }, set: { [weak self] in self?.setReactHaptics($0) }),
            ]),
            ReactionGroup(title: "Media", symbol: "music.note", color: .systemPink,
                          blurb: "Music, headphones and recording.", items: [
                ReactionItem(title: "Dance to music", hint: "Jiggles when Spotify or Music plays", get: { [unowned self] in reactMusic }, set: { [weak self] in self?.setReactMusic($0) }),
                ReactionItem(title: "Album cover in bubble", hint: "Spotify cover instead of notes", get: { [unowned self] in musicCover }, set: { [weak self] in self?.setMusicCover($0) }, parent: "Dance to music"),
                aware("Headphones", "Notices AirPods and Bluetooth audio", "reactAudio", { [unowned self] in reactAudio }),
                aware("Screen recorders", "A red dot when OBS, Loom & co. open", "reactRecorders", { [unowned self] in reactRecorders }),
            ]),
            ReactionGroup(title: "Mac health", symbol: "heart.text.square", color: .systemOrange,
                          blurb: "Battery, heat, memory and your connection.", items: [
                ReactionItem(title: "Battery & charger", hint: "Bolt on charge, cheer at 100%, slow when low", get: { [unowned self] in reactBattery }, set: { [weak self] in self?.setReactBattery($0) }),
                aware("Overheating & memory", "Glows and slows when it strains", "reactStrain", { [unowned self] in reactStrain }),
                aware("Low Power Mode", "Slows down to save energy too", "reactLowPower", { [unowned self] in reactLowPower }),
                aware("Low disk space", "Asks for help under 5 GB free", "reactDisk", { [unowned self] in reactDisk }),
                aware("Bluetooth battery", "Warns when a mouse or AirPods hit 20%", "reactBt", { [unowned self] in reactBt }),
                ReactionItem(title: "Offline buddy", hint: "Looks worried when the internet drops", get: { [unowned self] in reactOffline }, set: { [weak self] in self?.setReactOffline($0) }),
            ]),
            ReactionGroup(title: "Plug & files", symbol: "externaldrive", color: .systemTeal,
                          blurb: "Things you plug in and files that arrive. Downloads, AirDrop and Screenshots watch a folder, so they stay off until you switch them on yourself.", items: [
                aware("Drives", "Worries if a drive is pulled out", "reactDrives", { [unowned self] in reactDrives }),
                aware("USB devices", "Notices USB things plugged in or out", "reactUSB", { [unowned self] in reactUSB }),
                aware("Displays", "Notices screens coming and going", "reactDisplays", { [unowned self] in reactDisplays }),
                aware("Downloads", "A tick when a download finishes", "reactDownloads", { [unowned self] in reactDownloads }, optIn: true),
                aware("AirDrop", "A tray when a file arrives in Downloads", "reactAirDrop", { [unowned self] in reactAirDrop }, optIn: true),
                aware("Screenshots", "A camera flash for new screenshots", "reactScreenshot", { [unowned self] in reactScreenshot }, optIn: true),
            ]),
            ReactionGroup(title: "Daily life", symbol: "sun.max.fill", color: .systemIndigo,
                          blurb: "Little habits that make your buddy feel alive.", items: [
                ReactionItem(title: "Meeting mode", hint: "Hides while your camera or mic is on", get: { [unowned self] in reactMeeting }, set: { [weak self] in self?.setReactMeeting($0) }),
                ReactionItem(title: "Sleep when locked", hint: "Dozes off while your Mac is locked", get: { [unowned self] in reactLock }, set: { [weak self] in self?.setReactLock($0) }),
                ReactionItem(title: "Daily greeting", hint: "Waves the first time you unlock each day", get: { [unowned self] in reactGreet }, set: { [weak self] on in self?.reactGreet = on; self?.defaults.set(on, forKey: "reactGreet") }),
                ReactionItem(title: "Trophies", hint: "A cup for walking and streak milestones", get: { [unowned self] in reactTrophies }, set: { [weak self] in self?.setReactTrophies($0) }),
                ReactionItem(title: "Curious about new apps", hint: "Asks “?” about apps it hasn't seen", get: { [unowned self] in reactCurious }, set: { [weak self] in self?.setReactCurious($0) }),
            ]),
        ]
    }

    // MARK: Pages

    /// The home screen plus every page, built up front. `open` slides a page in by its title.
    func panelPages(width: CGFloat, open: @escaping (String) -> Void) -> (home: FlippedView, pages: [(title: String, view: FlippedView)]) {
        let groups = reactionGroups()
        var pages: [(title: String, view: FlippedView)] = [
            ("Buddy", buddyPage(width, open)),
            ("Movement & looks", movementPage(width)),
            ("Wardrobe", wardrobePage(width)),
        ]
        let reactions = reactionsPage(width, groups, open)
        pages.append(("Reactions", reactions.page))
        for (g, v) in zip(groups, reactions.groupPages) { pages.append((g.title, v)) }
        pages += [("Focus", focusPage(width)), ("Bedtime & calendar", bedtimePage(width)), ("Games", gamesPage(width)), ("App", appPage(width))]
        return (homePage(width, groups, open), pages)
    }

    /// Runs `action` after the panel has closed (anything that opens a file chooser or an alert).
    private func afterClosing(_ action: @escaping () -> Void) {
        panel.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { action() }
    }

    private func nav(_ b: RowBuilder, _ title: String, _ symbol: String, _ color: NSColor, summary: @escaping () -> String, open: @escaping (String) -> Void, page: String? = nil) {
        let row = NavRowView(title: title, symbol: symbol, color: color, summary: summary(), width: b.width) { open(page ?? title) }
        row.refresh = { [weak row] in row?.setSummary(summary()) }
        b.add(row)
    }

    // MARK: Home

    private func homePage(_ width: CGFloat, _ groups: [ReactionGroup], _ open: @escaping (String) -> Void) -> FlippedView {
        let b = RowBuilder(width: width)
        nav(b, "Buddy", "face.smiling", Accent.red, summary: { [unowned self] in spriteName(spritePath) }, open: open)
        nav(b, "Reactions", "bolt.fill", .systemOrange, summary: { [unowned self] in
            let g = reactionGroups(); let on = g.reduce(0) { $0 + $1.onCount }, all = g.reduce(0) { $0 + $1.items.count }
            return "\(on) of \(all) on" }, open: open)
        b.gap(6)
        nav(b, "Focus", "timer", Accent.teal, summary: { [unowned self] in
            focusPhase == .idle ? "Off · \(Int(focusMinutes)) min sessions" : focusSubtitle() }, open: open)
        nav(b, "Bedtime & calendar", "moon.zzz.fill", Accent.indigo, summary: { [unowned self] in
            napEnabled ? "Sleeps \(AppDelegate.clockString(napStart)) to \(AppDelegate.clockString(napEnd))" : "Bedtime off" }, open: open)
        b.gap(6)
        nav(b, "Games", "gamecontroller.fill", .systemGreen, summary: {
            let d = UserDefaults.standard; return "Best: runner \(d.integer(forKey: RunnerGame.bestKey)) · flappy \(d.integer(forKey: FlappyGame.bestKey))" }, open: open)
        nav(b, "App", "gearshape.fill", .systemGray, summary: { "Login, help, reset, quit" }, open: open)
        return b.finish()
    }

    // MARK: Buddy

    private func buddyPage(_ width: CGFloat, _ open: @escaping (String) -> Void) -> FlippedView {
        let b = RowBuilder(width: width)
        let groups = spriteGroups()
        let files = groups.flatMap(\.files)
        spriteTiles = [:]

        if files.isEmpty {
            b.hint("No buddies yet! Drop a GIF onto the pokéball up top, or tap “Add Your Own GIF” below.")
        } else {
            let home = groups.first { $0.files.contains { $0.path == spritePath } }?.name
            let selection = panelFilter ?? home ?? "All"
            if groups.count > 1 {
                b.flow((["All"] + groups.map(\.name)).map { name in
                    ChipButton(title: name, on: name == selection) { [weak self] in self?.panelFilter = name; self?.panel.reload() }
                })
                b.gap(4)
            }
            let shown = selection == "All" ? files : (groups.first { $0.name == selection }?.files ?? files)
            b.grid(shown.map { f in
                let tile = SpriteTile(name: spriteDisplayName(f.path), preview: { previewImage(for: f) }, checked: f.path == spritePath) { [weak self] in
                    self?.useSprite(f.path)
                }
                spriteTiles[f.path] = tile
                return tile
            }, columns: 4, cell: SpriteTile.size)
            prunePreviews(keeping: files)
        }
        b.gap(4)
        nav(b, "Movement & looks", "figure.walk", Accent.red, summary: { [unowned self] in
            "\(walker.wander ? "Roaming" : "Steady walk")\(walker.groundShadow ? " · shadow" : "")" }, open: open)
        nav(b, "Wardrobe", "tshirt.fill", Accent.pink, summary: { [unowned self] in
            wardrobeOn ? "On · \(pairings.count) paired" : "A different buddy per app" }, open: open)
        b.header("Add more buddies")
        b.action("Add Your Own GIF…", symbol: "plus.circle") { [weak self] in self?.afterClosing { self?.addSprites() } }
        b.action("Import Sprite Sheet…", symbol: "square.grid.3x3") { [weak self] in self?.afterClosing { self?.importSheetFromPanel() } }
        b.action("Open Sprites Folder", symbol: "folder") { [weak self] in self?.openFolder() }
        return b.finish()
    }

    // MARK: Movement & looks

    private func movementPage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("Movement · saved for \(spriteName(spritePath))")
        b.slider("Wiggle speed", low: "tortoise.fill", high: "hare.fill", range: animationRange, value: animationRate,
                 format: { Words.wiggle($0) }) { [weak self] v in self?.setAnimation(v) }
        b.slider("Stand higher or lower", low: "arrow.down", high: "arrow.up", range: offsetRange, value: Double(spriteOffset),
                 format: { Words.nudge($0, "lower", "higher") }) { [weak self] v in self?.setOffset(v) }
        b.switchRow("Face the other way", "Use this if your buddy walks backwards", walker.flipped) { [weak self] on in self?.setFlip(on) }
        b.switchRow("Roam around", "Wanders with random stops and turns", walker.wander) { [weak self] on in
            self?.setWander(on); self?.panel.refreshLive()
        }
        if Walker.hardwareNotch() != nil {
            b.header("Notch")
            let notchRows = DimGroup()
            var portalOn = notchPortal, useDefault = walker.notchUseDefault
            let adjustRows = DimGroup()
            b.switchRow("Jump through the notch", "Hops in one side, pops out the other", notchPortal) { [weak self] on in
                self?.setNotchPortal(on); portalOn = on
                adjustRows.set(on: on); notchRows.set(on: on && !useDefault)
                if on { self?.walker.showNotchGuide() }
            }
            adjustRows.rows.append(b.switchRow("Default portal", "Back to the real notch, no offset", walker.notchUseDefault) { [weak self] on in
                self?.setNotchDefault(on); useDefault = on
                notchRows.set(on: portalOn && !on)
            })
            adjustRows.set(on: notchPortal)
            notchRows.rows.append(b.slider("Portal position", low: "arrow.left", high: "arrow.right", range: notchShiftRange, value: Double(walker.notchShift),
                                           format: { Words.nudge($0, "left", "right") },
                                           onLive: { [weak self] v in self?.setNotchShift(v, commit: false) }) { [weak self] v in self?.setNotchShift(v, commit: true) })
            notchRows.rows.append(b.slider("Portal width", low: "arrow.down.right.and.arrow.up.left", high: "arrow.up.left.and.arrow.down.right", range: notchPadRange, value: Double(walker.notchPad),
                                           format: { Words.nudge($0, "narrower", "wider") },
                                           onLive: { [weak self] v in self?.setNotchPad(v, commit: false) }) { [weak self] v in self?.setNotchPad(v, commit: true) })
            notchRows.set(on: notchPortal && !walker.notchUseDefault)
        }
        b.header("Looks · for every buddy")
        b.switchRow("Ground shadow", "A soft shadow that leans with the sun", walker.groundShadow) { [weak self] on in self?.setGroundShadow(on) }
        b.switchRow("Footprints", "Tiny prints that fade behind it", walker.footprints) { [weak self] on in self?.setFootprints(on) }
        b.header("Speech bubbles")
        b.slider("Bubble: left / right", low: "arrow.left", high: "arrow.right", range: bubbleOffsetRange, value: Double(walker.bubbleDX),
                 format: { Words.nudge($0, "left", "right") },
                 onLive: { [weak self] v in self?.walker.bubbleDX = CGFloat(v.rounded()); self?.walker.bubblesMoved() }) { [weak self] v in
            self?.defaults.set(v.rounded(), forKey: "bubbleX") }
        b.slider("Bubble: up / down", low: "arrow.down", high: "arrow.up", range: bubbleOffsetRange, value: Double(walker.bubbleDY),
                 format: { Words.nudge($0, "down", "up") },
                 onLive: { [weak self] v in self?.walker.bubbleDY = CGFloat(v.rounded()); self?.walker.bubblesMoved() }) { [weak self] v in
            self?.defaults.set(v.rounded(), forKey: "bubbleY") }
        return b.finish()
    }

    // MARK: Wardrobe

    private func wardrobePage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        let buddyName = spriteName(spritePath)
        b.switchRow("Match buddy to app", "A different buddy for each app", wardrobeOn) { [weak self] on in self?.setWardrobe(on) }
        if let app = menuTargetApp {
            let paired = pairings[app.id] == spritePath && spritePath != nil
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id).map { url -> NSImage in
                let i = NSWorkspace.shared.icon(forFile: url.path); i.size = NSSize(width: 16, height: 16); return i
            }
            b.action(paired ? "Unpair \(buddyName) from \(app.name)" : "Pair \(buddyName) with \(app.name)", icon: icon) { [weak self] in
                self?.togglePair(); self?.panel.reload()
            }
        }
        let list = pairings.filter { FileManager.default.fileExists(atPath: $0.value) }.sorted { appName($0.key) < appName($1.key) }
        if list.isEmpty {
            b.hint("Open an app, then pair your current buddy with it here. Every other app gets your usual buddy.")
        } else {
            b.header("Pairings")
            for (id, path) in list {
                b.action("\(appName(id)) → \(spriteName(path))", symbol: "xmark.circle") { [weak self] in
                    self?.setPairing(id, nil); self?.wardrobeActivate(self?.lastApp?.id ?? ""); self?.panel.reload()
                }
            }
            b.action("Clear All Pairings", symbol: "trash", tint: .secondaryLabelColor) { [weak self] in self?.clearPairings(); self?.panel.reload() }
        }
        return b.finish()
    }

    // MARK: Reactions

    /// The Reactions page lists the groups, each with one master switch (it flips the whole group; tap the row to choose one by one).
    private func reactionsPage(_ width: CGFloat, _ groups: [ReactionGroup], _ open: @escaping (String) -> Void) -> (page: FlippedView, groupPages: [FlippedView]) {
        var groupPages: [FlippedView] = []
        var rowsByGroup: [[SwitchRowView]] = []
        for g in groups {   // each group's own page, one switch per reaction
            let b = RowBuilder(width: width)
            b.hint(g.blurb)
            var rows: [String: SwitchRowView] = [:], all: [SwitchRowView] = []
            for item in g.items {
                let row = b.switchRow(item.title, item.hint, item.get()) { on in item.set(on) }
                rows[item.title] = row; all.append(row)
            }
            for item in g.items { if let p = item.parent, let parentRow = rows[p] {   // the cover dims with Dance to music
                let dim = DimGroup(); dim.rows.append(rows[item.title]!)
                let was = parentRow.onChange
                parentRow.onChange = { on in was?(on); dim.set(on: on) }
                dim.set(on: g.items.first { $0.title == p }?.get() ?? true)
            } }
            groupPages.append(b.finish()); rowsByGroup.append(all)
        }
        let b = RowBuilder(width: width)
        b.hint("Choose what your buddy reacts to. Flip a whole group with its switch, or tap in to pick one by one.")
        for (gi, g) in groups.enumerated() {
            let row = NavRowView(title: g.title, symbol: g.symbol, color: g.color, summary: g.summary, width: width,
                                 master: (on: g.onCount > 0, change: { [weak self] on in
                for item in g.items where !on || !item.optIn { item.set(on) }   // a master switch never turns on what needs folder access
                for (r, item) in zip(rowsByGroup[gi], g.items) { r.setOn(item.get()) }
                _ = self
            })) { open(g.title) }
            row.refresh = { [weak row, weak self] in
                guard let self, let g = self.reactionGroups().first(where: { $0.title == g.title }) else { return }
                row?.setSummary(g.summary); row?.setMaster(on: g.onCount > 0)
            }
            b.add(row)
        }
        return (b.finish(), groupPages)
    }

    // MARK: Focus

    private func focusPage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        let focusRow = b.switchRow("Focus timer", focusSubtitle(), focusPhase != .idle) { _ in }
        focusRow.onChange = { [weak self, weak focusRow] on in
            guard let self else { return }
            if on { self.startFocus() } else { self.stopFocus() }
            focusRow?.setOn(self.focusPhase != .idle)
            focusRow?.setSubtitle(self.focusSubtitle())
            self.panel.refreshLive()
        }
        b.slider("Focus for", low: "minus", high: "plus", range: 5...90, value: focusMinutes,
                 format: { "\(Int((($0 / 5).rounded()) * 5)) min" }) { [weak self] v in self?.setFocusLength((v / 5).rounded() * 5) }
        b.slider("Break for", low: "minus", high: "plus", range: 0...30, value: breakMinutes,
                 format: { $0.rounded() == 0 ? "No break" : "\(Int($0.rounded())) min" }) { [weak self] v in self?.setBreakLength(v.rounded()) }
        b.switchRow("Nap during breaks", "Your buddy sleeps until it's over", focusNap) { [weak self] on in self?.setFocusNap(on) }
        b.hint("Your buddy walks quickly while you focus, cheers at the end, then naps for your break.")
        return b.finish()
    }

    // MARK: Bedtime & calendar

    private func bedtimePage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("Bedtime")
        let sleepRows = DimGroup()
        b.switchRow("Sleep at night", "Sleeps between bedtime and wake-up", napEnabled) { [weak self] on in
            self?.setNapEnabled(on); sleepRows.set(on: on)
        }
        sleepRows.rows.append(b.slider("Goes to bed at", low: "moon.fill", high: "sun.max.fill", range: napTimeRange, value: napStart,
                 format: { AppDelegate.clockString(($0 * 2).rounded() / 2) }) { [weak self] v in self?.setNapTimes(start: (v * 2).rounded() / 2, end: nil) })
        sleepRows.rows.append(b.slider("Wakes up at", low: "moon.fill", high: "sun.max.fill", range: napTimeRange, value: napEnd,
                 format: { AppDelegate.clockString(($0 * 2).rounded() / 2) }) { [weak self] v in self?.setNapTimes(start: nil, end: (v * 2).rounded() / 2) })
        sleepRows.rows.append(b.slider("How low it lies", low: "arrow.up.to.line", high: "arrow.down.to.line", range: napDipRange, value: Double(walker.napDip),
                 format: { "\(Int($0.rounded())) pt" }) { [weak self] v in self?.setNapDip(v) })
        sleepRows.set(on: napEnabled)
        if Walker.hardwareNotch() != nil {
            let bed = b.switchRow("Sleep in the notch", "Tucks in behind the notch at bedtime", walker.notchBed) { [weak self] on in self?.setNotchBed(on) }
            sleepRows.rows.append(bed)
            sleepRows.set(on: napEnabled)
        }
        if walker.asleep || enabled {
            b.switchRow("Nap now", "Puts your buddy to sleep right away", walker.asleep) { [weak self] on in
                if on { self?.takeNap() } else { self?.wakeSprite() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.panel.refreshLive() }
            }
        }

        b.header("Calendar")
        let leadRows = DimGroup()
        let calRow = b.switchRow("Calendar heads-up", "Says “!” before your next event", reactCalendar) { _ in }
        calRow.onChange = { [weak self, weak calRow] on in self?.setReactCalendar(on, row: calRow); leadRows.set(on: on) }
        leadRows.rows.append(b.slider("Heads-up time", low: "clock", high: "clock.badge", range: 1...15, value: calendarLeadMinutes,
                 format: { "\(Int($0.rounded())) min before" }) { [weak self] v in self?.setCalendarLead(v.rounded()) })
        leadRows.set(on: reactCalendar)
        return b.finish()
    }

    // MARK: Games

    private func gamesPage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        let d = UserDefaults.standard
        b.hint("Little games that play right in the menu bar, with your buddy as the player. Space or ↑ jumps or flaps, Esc quits.")
        func game(_ title: String, _ symbol: String, _ color: NSColor, _ summary: String, _ start: @escaping () -> Void) {
            b.add(NavRowView(title: title, symbol: symbol, color: color, summary: summary, width: width) { [weak self] in self?.panel.close(); start() })
        }
        game("Menu Bar Runner", "figure.run", .systemGreen, "Jump the cacti · double jump in the air · Best \(d.integer(forKey: RunnerGame.bestKey))") { [weak self] in self?.startGame() }
        game("Flappy Buddy", "bird.fill", .systemTeal, "Flap through the pipes · Best \(d.integer(forKey: FlappyGame.bestKey))") { [weak self] in self?.startFlappy() }
        return b.finish()
    }

    // MARK: App

    private func appPage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        let login = b.switchRow("Start at login", "Opens WindowWalker when you log in", SMAppService.mainApp.status == .enabled) { _ in }
        login.onChange = { [weak self, weak login] on in
            if (SMAppService.mainApp.status == .enabled) != on { self?.toggleLogin() }
            login?.setOn(SMAppService.mainApp.status == .enabled)   // show what really happened (approval, errors)
        }
        b.action("Help & Symbols…", symbol: "questionmark.circle") { [weak self] in self?.afterClosing { self?.showHelp() } }
        b.action("About WindowWalker", symbol: "info.circle") { [weak self] in self?.afterClosing { self?.showAbout() } }
        b.action("Reset All Settings…", symbol: "arrow.counterclockwise") { [weak self] in self?.afterClosing { self?.resetSettings() } }
        b.action("Quit WindowWalker", symbol: "power") { NSApp.terminate(nil) }

        let files = spriteFiles()
        b.header("Your stats")
        b.hint(statsText(total: files.count, files: files))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        b.hint("WindowWalker \(version)")
        return b.finish()
    }
}
