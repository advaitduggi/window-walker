import AppKit
import ServiceManagement

/// The pages of the settings panel. The panel opens on a short **home** screen (who is out, the daily sliders and one big row per
/// topic); a row slides in its page, with a Back bar on top. Every page is built up front when the panel opens (cheap rows, previews
/// load only when drawn) and freed when it closes. Rows keep their plain titles, because the self-test finds the switches by them.
///
/// Pages: Looks (everyday looks) > Fine-tune, Wardrobe · Reactions (quick setup) > Developer, Media, Mac health,
/// Plug & files, Daily life · Time (focus, sleep, calendar) · More.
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
                ReactionItem(title: "Haptic taps", hint: "A trackpad tap when Claude needs you", get: { [unowned self] in reactHaptics }, set: { [weak self] in self?.setReactHaptics($0) }),
            ]),
            ReactionGroup(title: "Media", symbol: "music.note", color: .systemPink,
                          blurb: "Music, headphones and recording.", items: [
                ReactionItem(title: "Dance to music", hint: "Jiggles when Spotify or Music plays", get: { [unowned self] in reactMusic }, set: { [weak self] in self?.setReactMusic($0) }),
                ReactionItem(title: "Album cover in bubble", hint: "Spotify cover instead of notes", get: { [unowned self] in musicCover }, set: { [weak self] in self?.setMusicCover($0) }, parent: "Dance to music"),
                ReactionItem(title: "Pop on new song", hint: "A little reaction when the song changes", get: { [unowned self] in musicCoverPop }, set: { [weak self] in self?.setMusicCoverPop($0) }, parent: "Dance to music"),
                aware("Headphones", "Notices AirPods and Bluetooth audio", "reactAudio", { [unowned self] in reactAudio }),
                aware("Screen recorders", "A red dot when OBS, Loom & co. open", "reactRecorders", { [unowned self] in reactRecorders }),
            ]),
            ReactionGroup(title: "Mac health", symbol: "heart.text.square", color: .systemOrange,
                          blurb: "Battery, heat, memory and your connection.", items: [
                ReactionItem(title: "Battery & charger", hint: "Bolt on charge, cheer at 100%", get: { [unowned self] in reactBattery }, set: { [weak self] in self?.setReactBattery($0) }),
                aware("Overheating & memory", "Glows and slows when it strains", "reactStrain", { [unowned self] in reactStrain }),
                ReactionItem(title: "Turn off Stay awake at low battery", hint: "Lets the Mac sleep again at 20%", get: { [unowned self] in stayAwakeLowBattery }, set: { [weak self] on in self?.defaults.set(on, forKey: "stayAwakeLowBattery") }),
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
                ReactionItem(title: "Treasure hunting", hint: "Brings back finds when you return", get: { [unowned self] in reactGifts }, set: { [weak self] on in self?.reactGifts = on; self?.defaults.set(on, forKey: "reactGifts") }),
                ReactionItem(title: "Hover to pet", hint: "Rest the pointer on it for a heart", get: { [unowned self] in reactPet }, set: { [weak self] on in self?.reactPet = on; self?.defaults.set(on, forKey: "reactPet"); self?.configurePet() }),
                ReactionItem(title: "Trophies", hint: "A cup for walking, streaks and catches", get: { [unowned self] in reactTrophies }, set: { [weak self] in self?.setReactTrophies($0) }),
                ReactionItem(title: "Curious about new apps", hint: "Asks “?” about apps it hasn't seen", get: { [unowned self] in reactCurious }, set: { [weak self] in self?.setReactCurious($0) }),
            ]),
        ]
    }

    // MARK: Pages

    /// The home screen plus every page, built up front. `open` slides a page in by its title.
    /// `homeOnly`: the tray itself shows only the home card; the settings pages are the Settings window's business (it builds its own). Building them for
    /// every click on the ball cost most of the ~150 ms stall, so the tray skips them (the self-test, which clicks the pages' switches, still builds them).
    func panelPages(width: CGFloat, homeOnly: Bool = false, open: @escaping (String) -> Void) -> (home: FlippedView, pages: [(title: String, view: FlippedView)]) {
        let groups = reactionGroups()
        if homeOnly { return (homePage(width, groups, open), []) }
        var pages: [(title: String, view: FlippedView)] = [
            ("Looks", looksPage(width, open)),
            ("Wardrobe", wardrobePage(width)),
        ]
        let reactions = reactionsPage(width, groups, open)
        pages.append(("Reactions", reactions.page))
        for (g, v) in zip(groups, reactions.groupPages) { pages.append((g.title, v)) }
        pages += [("Time", timePage(width)), ("More", appPage(width))]
        return (homePage(width, groups, open), pages)
    }

    /// Runs `action` after the panel has closed (anything that opens a file chooser or an alert).
    func afterClosing(_ action: @escaping () -> Void) {
        panel.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { action() }
    }

    private func nav(_ b: RowBuilder, _ title: String, _ symbol: String, _ color: NSColor, summary: @escaping () -> String, open: @escaping (String) -> Void, page: String? = nil) {
        let row = NavRowView(title: title, symbol: symbol, color: color, summary: summary(), width: b.width) { open(page ?? title) }
        row.refresh = { [weak row] in row?.setSummary(summary()) }
        b.add(row)
    }

    // MARK: Home

    /// The home screen's scrolling part: only the System card. Everything above it (header, banners, Quick Swap, Controls) lives in `PanelView`.
    private func homePage(_ width: CGFloat, _ groups: [ReactionGroup], _ open: @escaping (String) -> Void) -> FlippedView {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        let m = MetricsView(app: self, width: width)
        root.addSubview(m)
        root.frame.size.height = m.frame.height
        return root
    }

    // MARK: Looks

    /// How the buddy walks and looks. (Choosing a buddy happens in the picker: the pokéball button in the header.)
    private func looksPage(_ width: CGFloat, _ open: @escaping (String) -> Void) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("Walking")
        b.switchRow("Roam around", "Wanders with random stops", walker.wander) { [weak self] on in
            self?.setWander(on); self?.panel.refreshLive()
        }
        b.switchRow("Ground shadow", "Soft shadow under the buddy", walker.groundShadow) { [weak self] on in self?.setGroundShadow(on) }
        b.switchRow("Footprints", "Tiny prints that fade", walker.footprints) { [weak self] on in self?.setFootprints(on) }
        let shinyRow = b.switchRow("Shiny version", hasShinyArt(spritePath) ? "Alternate colours" : "No shiny art for this buddy", isShiny(spritePath)) { [weak self] on in
            self?.setShiny(on, for: self?.spritePath)
        }
        if !hasShinyArt(spritePath) { shinyRow.setDimmed(true) }
        b.header("Animations", info: "Lines every animation up with the walk (size, height, sideways place) the first time a buddy is opened, and keeps the looks the app made current. Looks you saved are never overwritten. Re-sync solves them again.")
        b.switchRow("Keep animations in sync", "Matches each one to the walk", smartIntegration || autoSync) { [weak self] on in self?.setSync(on) }
        resyncRow(b)
        b.header("Size and fit", info: "How far a buddy's bottom edge may hang below the bar, as a share of its own height. Buddies the app sized follow it; sizes you chose are kept. The gap above the head is the space left under the bar's top. Smaller gap = bigger buddy.")
        b.slider("Overlap below the bar", low: "arrow.up.to.line", high: "arrow.down.to.line", range: 0...40, value: (maxOverlap * 100).rounded(),
                 format: { "\(Int($0.rounded()))%" }) { [weak self] v in self?.setMaxOverlap(v / 100) }
        b.hint("Max share of the buddy under the bar")
        b.slider("Gap above the head", low: "arrow.down.to.line", high: "arrow.up.to.line", range: 0...12, value: topMargin,
                 format: { String(format: "%.1f pt", ($0 * 2).rounded() / 2) }) { [weak self] v in self?.setTopMargin(v) }
        b.hint("Space between the head and the bar's top")
        #if SELFTEST
        b.switchRow("Face the other way", "Use this if your buddy walks backwards", walker.flipped) { [weak self] on in self?.setFlip(on) }   // gone from the app (the preview's turn buttons replace it); kept for the self-test
        #endif
        notchRows(b)
        b.header("Share looks", info: "Saves every buddy's sizes, heights, directions, speeds and frame edits as one file you can import on another Mac with the same buddies. No pictures are included.")
        b.action("Export looks…", symbol: "square.and.arrow.up") { [weak self] in self?.exportLooks() }
        b.action("Import looks…", symbol: "square.and.arrow.down") { [weak self] in self?.importLooks() }
        if canUndoLooksImport {
            b.action("Undo last import", symbol: "arrow.uturn.backward") { [weak self] in
                guard let self else { return }
                _ = self.undoLooksImport()
            }
        }
        b.gap(4)
        nav(b, "Wardrobe", "tshirt", Accent.pink, summary: { [unowned self] in
            wardrobeOn ? "On · \(pairings.count) paired" : "A different buddy per app" }, open: open)
        return b.finish()
    }

    /// One switch for the two prefs: shows on when either is on, writes both.
    func setSync(_ on: Bool) { setSmartIntegration(on); setAutoSync(on) }

    /// The picker's two "add" rows close the panel first (they open a file chooser).
    func addFromPicker() { afterClosing { [weak self] in self?.addSprites() } }
    func importFromPicker() { afterClosing { [weak self] in self?.importSheetFromPanel() } }

    // MARK: Notch and re-sync (rows of the Looks page)

    private func notchRows(_ b: RowBuilder) {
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
    }

    /// "Re-sync all buddies": a short choice after the click (keep my edits | include my edits), progress with Stop while it runs, Undo after.
    private func resyncRow(_ b: RowBuilder) {
        weak var rowRef: ActionRowView?
        if resyncRunning {
            b.action("Stop re-sync", symbol: "stop.fill") { [weak self] in self?.cancelResync(); self?.resyncMessage = "Stopping after this buddy"; self?.panel.reload() }
        } else {
            let row = ActionRowView(title: "Re-sync all buddies", symbol: "arrow.triangle.2.circlepath", width: b.width) { [weak self] in
                guard let self, let row = rowRef else { return }
                self.showResyncMenu(from: row)
            }
            rowRef = row
            b.add(row)
        }
        if !resyncMessage.isEmpty || resyncRunning {
            let hint = HintRowView(text: resyncMessage, width: b.width)
            resyncHint = hint
            b.add(hint)
        }
    }
    private func showResyncMenu(from view: NSView) {
        let m = NSMenu(); m.autoenablesItems = false
        var holders: [MenuAction] = []
        func add(_ title: String, _ run: @escaping () -> Void) {
            let h = MenuAction(run); holders.append(h)
            let it = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""); it.target = h
            m.addItem(it)
        }
        add("Keep my edits") { [weak self] in self?.startResyncAll(.autoOnly, confirm: false) }
        add("Include my edits") { [weak self] in self?.startResyncAll(.everything, confirm: false) }   // every run is backed up: Undo replaces the question
        if canUndoResync {
            m.addItem(.separator())
            add("Undo last re-sync (\(resyncBackupCount))") { [weak self] in
                guard let self else { return }
                let n = self.undoResync(); self.resyncMessage = "Put back \(n) buddies"; self.panel.reload()
            }
        }
        objc_setAssociatedObject(view, &Self.menuKey, holders, .OBJC_ASSOCIATION_RETAIN)
        m.popUp(positioning: nil, at: NSPoint(x: 16, y: view.bounds.height), in: view)
    }
    private static var menuKey = 0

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
            b.hint("Open an app, then pair your buddy here")
        } else {
            b.header("Pairings")
            for (id, path) in list {
                b.action("\(appName(id)) → \(spriteName(path))", symbol: "xmark.circle") { [weak self] in
                    self?.setPairing(id, nil); self?.wardrobeActivate(self?.lastApp?.id ?? ""); self?.panel.reload()
                }
            }
            b.action("Clear All Pairings", symbol: "trash", tint: Theme.inkSoft) { [weak self] in self?.clearPairings(); self?.panel.reload() }
        }
        // The buddy's size and height per display (monitors differ in resolution, so the menu bar differs in height).
        b.header("Displays", info: "A saved look is used whenever that display is the main one: size, height and every animation's look. Pairing a buddy with an app picks the buddy; this picks how it looks on that display.")
        if let d = mainDisplay, let p = spritePath {
            let saved = hasProfile(p, on: d.id)
            b.action(saved ? "Update \(buddyName) for \(d.name)" : "Save \(buddyName)'s size for \(d.name)", symbol: saved ? "arrow.triangle.2.circlepath" : "display") { [weak self] in
                self?.saveDisplayProfile(); self?.panel.reload()
            }
            for pr in profilesOf(p) {
                b.action("\(pr.name) · size \(Int(pr.size))", symbol: "xmark.circle") { [weak self] in self?.removeDisplayProfile(pr.id, path: p); self?.panel.reload() }
            }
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
        soundSection(b)
        b.header("Quick setup")
        let essentials: Set<String> = ["Claude Code", "Build buddy", "Git buddy", "Progress trail", "Battery & charger", "Low disk space", "Meeting mode", "Sleep when locked"]
        let quiet: Set<String> = ["Claude Code", "Meeting mode"]
        let everything = Set(groups.flatMap(\.items).filter { !$0.optIn }.map(\.title))
        let current = Set(groups.flatMap(\.items).filter { $0.get() }.map(\.title))
        func apply(_ keep: Set<String>) {
            for item in groups.flatMap(\.items) where !item.optIn || !keep.contains(item.title) { item.set(keep.contains(item.title)) }
            panel.reload()
        }
        b.flow([("Everything", everything), ("Essentials", essentials), ("Quiet", quiet)].map { name, set in
            ChipButton(title: name, on: current.isSuperset(of: set) && current.subtracting(set).isSubset(of: groups.flatMap(\.items).filter(\.optIn).map(\.title))) { apply(set) }
        })
        b.gap(2)
        b.header("Or choose by topic")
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

    // MARK: Sound (optional 8-bit blips, Chirps.swift)

    private func soundSection(_ b: RowBuilder) {
        b.header("Wild Pokémon", info: "Now and then a wild Pokémon turns up on the bar while your buddy is out and awake. Fight it, catch it or run. At most 8 a day, never during a Focus or a meeting. Needs the encounter data from Scripts/fetch-pokemon.sh.")
        b.flow([("Off", 0), ("Rare", 90), ("Normal", 40), ("Often", 15)].map { name, minutes in
            ChipButton(title: name, on: wild.everyMinutes == minutes) { [weak self] in self?.wild.setEvery(minutes); self?.settingsWindow?.rebuildPage() }
        })
        b.switchRow("Only new Pokémon", "Caught ones stay away", wild.onlyNew) { [weak self] on in self?.wild.setOnlyNew(on) }
        b.switchRow("Habitat boosts", "The Mac's day tilts who comes", wild.habitatOn) { [weak self] on in self?.wild.setHabitat(on) }
        b.switchRow("Legendary visits", "About one in a hundred", wild.legendaryOn) { [weak self] on in self?.wild.setLegendary(on) }
        b.switchRow("Dodge window", "Press Space as it strikes", wild.dodgeOn) { [weak self] on in self?.wild.setDodge(on) }
        b.hint("How long one waits before it leaves")
        b.flow([1, 3, 5].map { m in
            ChipButton(title: "\(m) min", on: wild.stayMinutes == m) { [weak self] in self?.wild.setStay(m); self?.settingsWindow?.rebuildPage() }
        })
        b.header("Sound", info: "Tiny 8-bit sounds made on the spot, no audio files. They stay quiet in meetings, while the screen is locked, at bedtime, during a Focus, while the microphone is in use and, if you like, while other audio plays. At most one every 2 seconds.")
        let dim = DimGroup()
        let master = b.switchRow("Sound blips", "Tiny 8-bit sounds on key moments", Chirps.enabled) { [weak self] on in self?.setChirps(on); dim.set(on: on) }
        let volume = b.slider("Volume", low: "speaker.fill", high: "speaker.wave.3.fill", range: 0...100, value: (Chirps.volume * 100).rounded(),
                              format: { "\(Int($0.rounded()))%" }) { [weak self] v in self?.setChirpVolume(v / 100) }
        let quiet = b.switchRow("Quiet when other audio plays", "Stays silent over music and calls", Chirps.quietWhenAudio) { [weak self] on in self?.defaults.set(on, forKey: "chirpQuiet") }
        let tick = b.switchRow("Tiny tick on small bubbles", "A soft blip for quick bubbles", Chirps.tickOnSmall) { [weak self] on in self?.defaults.set(on, forKey: "chirpTick") }
        let chips = [Chirp.hello, .done, .attention, .alert, .sparkle].map { c in ChipButton(title: c.rawValue, on: false) { Chirps.shared.play(c, preview: true) } }   // previews skip the quiet gates, not the switch or the rate limit
        b.flow(chips)
        dim.rows += [volume, quiet, tick]
        dim.set(on: Chirps.enabled)
        _ = master
        b.gap(4)
    }

    // MARK: Focus

    private func timePage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("Focus")
        focusSection(b)
        bedtimeSection(b)
        return b.finish()
    }

    private func focusSection(_ b: RowBuilder) {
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
    }

    // MARK: Bedtime & calendar

    private func bedtimeSection(_ b: RowBuilder) {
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
    }

    // MARK: App

    private func appPage(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("Startup")
        let login = b.switchRow("Start at login", "Opens when you log in", SMAppService.mainApp.status == .enabled) { _ in }
        login.onChange = { [weak self, weak login] on in
            if (SMAppService.mainApp.status == .enabled) != on { self?.toggleLogin() }
            login?.setOn(SMAppService.mainApp.status == .enabled)   // show what really happened (approval, errors)
        }
        b.header("Help")
        b.action("Replay hints", symbol: "lightbulb") { [weak self] in UserDefaults.standard.set(0, forKey: "seenHelpHint"); self?.settingsWindow?.replayHints() }
        b.action("Replay editor tour", symbol: "play.circle") { [weak self] in self?.settingsWindow?.replayTour() }
        b.action("Help & Symbols…", symbol: "questionmark.circle") { [weak self] in self?.afterClosing { self?.showHelp() } }
        b.action("About WindowWalker", symbol: "info.circle") { [weak self] in self?.afterClosing { self?.showAbout() } }
        b.action("Credits", symbol: "heart.text.square") { CreditsWindowController.shared.show() }
        b.hint("Who drew the sprites")
        b.header("Stay awake", info: "Stay awake keeps the Mac from sleeping, lid closed too. It needs one small permission file, /etc/sudoers.d/windowwalker-stayawake, which allows only “pmset -a disablesleep 0” and “1”. Nothing else is installed. Remove deletes it and turns Stay awake off first.")
        b.hint("Turns Stay awake off by itself after this long")
        b.flow([("Off", 0.0), ("2 h", 2), ("4 h", 4), ("8 h", 8)].map { name, h in
            ChipButton(title: name, on: stayAwakeCapHours == h) { [weak self] in self?.setStayAwakeCap(h); self?.settingsWindow?.rebuildPage() }
        })
        b.action("Remove Stay awake permission…", symbol: "bolt.slash") { [weak self] in self?.removeStayAwakePermission() }
        b.header("Files")
        b.action("Open Sprites Folder", symbol: "folder") { [weak self] in self?.openFolder() }
        b.header("Data")
        b.action("Reset All Settings…", symbol: "arrow.counterclockwise") { [weak self] in self?.afterClosing { self?.resetSettings() } }
        b.hint("Reset puts every setting back and cannot be undone")
        b.action("Reset buddy", symbol: "arrow.counterclockwise") { [weak self] in self?.resetBuddy() }
        b.hint("Clears bubbles and animations in progress; keeps your settings")
        b.gap(6)
        b.action("Quit WindowWalker", symbol: "power") { NSApp.terminate(nil) }
        let files = spriteFiles()
        b.gap(8)
        b.hint(statsText(total: files.count, files: files))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        b.hint("WindowWalker \(version)")
        return b.finish()
    }
}
