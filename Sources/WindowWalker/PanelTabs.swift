import AppKit
import ServiceManagement

/// The four tabs of the settings panel. Each is built up front when the panel opens (cheap rows, previews load only when drawn).
/// Rows keep their plain titles, because the self-test finds the switches by them.
extension AppDelegate {
    func panelTabs(width: CGFloat) -> [(title: String, view: FlippedView)] {
        [("Buddy", buddyTab(width)), ("Reactions", reactionsTab(width)), ("Time", timeTab(width)), ("More", moreTab(width))]
    }

    /// Runs `action` after the panel has closed (anything that opens a file chooser or an alert).
    private func afterClosing(_ action: @escaping () -> Void) {
        panel.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { action() }
    }

    // MARK: Buddy

    private func buddyTab(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        let groups = spriteGroups()
        let files = groups.flatMap(\.files)
        let buddyName = spriteName(spritePath)
        spriteTiles = [:]

        // Pick: franchise chips, then the grid.
        if files.isEmpty {
            b.hint("No buddies yet! Drop a GIF onto the pokéball up top, or tap “Add Your Own GIF” below.")
        } else {
            let home = groups.first { $0.files.contains { $0.path == spritePath } }?.name
            let selection = panelFilter ?? home ?? "All"
            b.flow((["All"] + groups.map(\.name)).map { name in
                ChipButton(title: name, on: name == selection) { [weak self] in self?.panelFilter = name; self?.panel.reload() }
            })
            b.gap(4)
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
        b.action("Add Your Own GIF…", symbol: "plus.circle") { [weak self] in self?.afterClosing { self?.addSprites() } }
        b.action("Import Sprite Sheet…", symbol: "square.grid.3x3") { [weak self] in self?.afterClosing { self?.importSheetFromPanel() } }
        b.action("Open Sprites Folder", symbol: "folder") { [weak self] in self?.openFolder() }

        // Adjust: remembered separately for each buddy.
        b.header("Movement · saved for \(buddyName)")
        b.slider("Wiggle speed", low: "tortoise.fill", high: "hare.fill", range: animationRange, value: animationRate,
                 format: { Words.wiggle($0) }) { [weak self] v in self?.setAnimation(v) }
        b.slider("Stand higher or lower", low: "arrow.down", high: "arrow.up", range: offsetRange, value: Double(spriteOffset),
                 format: { Words.nudge($0, "lower", "higher") }) { [weak self] v in self?.setOffset(v) }
        b.switchRow("Face the other way", "Use this if your buddy walks backwards", walker.flipped) { [weak self] on in self?.setFlip(on) }
        if Walker.hardwareNotch() != nil {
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
        b.switchRow("Roam around", "Wanders with random stops and turns", walker.wander) { [weak self] on in
            self?.setWander(on); self?.panel.refreshLive()
        }
        b.header("Looks · for every buddy")
        b.switchRow("Ground shadow", "A soft shadow that leans with the sun", walker.groundShadow) { [weak self] on in self?.setGroundShadow(on) }
        b.switchRow("Footprints", "Tiny prints that fade behind it", walker.footprints) { [weak self] on in self?.setFootprints(on) }

        // Wardrobe: a different buddy for each app.
        b.header("Wardrobe")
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

    private func reactionsTab(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("Work")
        b.switchRow("Claude Code", "Follows what Claude Code is doing", reactClaude) { [weak self] on in self?.setReactClaude(on) }
        b.switchRow("Build buddy", "Cheers when your builds pass or fail", reactBuild) { [weak self] on in self?.setReactBuild(on) }
        b.switchRow("Git buddy", "Rocket on push, shake on conflict", reactGit) { [weak self] on in self?.setReactGit(on) }
        b.switchRow("Long commands", "Rings a bell when a 2+ min command ends", reactLong) { [weak self] on in self?.setReactLong(on) }
        b.switchRow("Progress trail", "A line along the bar while it works", reactTrail) { [weak self] on in self?.setReactTrail(on) }
        b.switchRow("Meeting mode", "Hides while your camera or mic is on", reactMeeting) { [weak self] on in self?.setReactMeeting(on) }

        b.header("Around your Mac")
        let coverRows = DimGroup()
        let musicRow = b.switchRow("Dance to music", "Jiggles when Spotify or Music plays", reactMusic) { _ in }
        musicRow.onChange = { [weak self] on in self?.setReactMusic(on); coverRows.set(on: on) }
        coverRows.rows.append(b.switchRow("Album cover in bubble", "Spotify cover instead of notes", musicCover) { [weak self] on in self?.setMusicCover(on) })
        coverRows.set(on: reactMusic)
        b.switchRow("Battery & charger", "Bolt on charge, cheer at 100%, slow when low", reactBattery) { [weak self] on in self?.setReactBattery(on) }
        b.switchRow("Sleep when locked", "Dozes off while your Mac is locked", reactLock) { [weak self] on in self?.setReactLock(on) }
        b.switchRow("Offline buddy", "Looks worried when the internet drops", reactOffline) { [weak self] on in self?.setReactOffline(on) }
        b.switchRow("Haptic taps", "A tap on your trackpad when Claude needs you", reactHaptics) { [weak self] on in self?.setReactHaptics(on) }
        b.switchRow("Trophies", "A cup for walking and streak milestones", reactTrophies) { [weak self] on in self?.setReactTrophies(on) }
        b.switchRow("Daily greeting", "Waves the first time you unlock each day", reactGreet) { [weak self] on in self?.reactGreet = on; self?.defaults.set(on, forKey: "reactGreet") }
        b.switchRow("Curious about new apps", "Asks “?” about apps it hasn't seen", reactCurious) { [weak self] on in self?.setReactCurious(on) }

        b.header("Mac awareness")
        b.switchRow("Headphones", "Notices AirPods and Bluetooth audio", reactAudio) { [weak self] on in self?.setAwareness("reactAudio", on) }
        b.switchRow("Drives", "Worries if a drive is pulled out", reactDrives) { [weak self] on in self?.setAwareness("reactDrives", on) }
        b.switchRow("Displays", "Notices screens coming and going", reactDisplays) { [weak self] on in self?.setAwareness("reactDisplays", on) }
        b.switchRow("Overheating & memory", "Glows and slows when it strains", reactStrain) { [weak self] on in self?.setAwareness("reactStrain", on) }
        b.switchRow("Low Power Mode", "Slows down to save energy too", reactLowPower) { [weak self] on in self?.setAwareness("reactLowPower", on) }
        b.switchRow("Low disk space", "Asks for help under 5 GB free", reactDisk) { [weak self] on in self?.setAwareness("reactDisk", on) }
        b.switchRow("Downloads", "A tick when a download finishes", reactDownloads) { [weak self] on in self?.setAwareness("reactDownloads", on) }
        b.switchRow("Bluetooth battery", "Warns when a mouse or AirPods hit 20%", reactBt) { [weak self] on in self?.setAwareness("reactBt", on) }
        b.switchRow("USB devices", "Notices USB things plugged in or out", reactUSB) { [weak self] on in self?.setAwareness("reactUSB", on) }
        b.switchRow("AirDrop", "A tray when a file arrives in Downloads", reactAirDrop) { [weak self] on in self?.setAwareness("reactAirDrop", on) }
        b.switchRow("Screen recorders", "A red dot when OBS, Loom & co. open", reactRecorders) { [weak self] on in self?.setAwareness("reactRecorders", on) }
        b.switchRow("Screenshots", "A camera flash for new screenshots", reactScreenshot) { [weak self] on in self?.setAwareness("reactScreenshot", on) }

        b.header("Play")
        b.action("Menu Bar Runner", symbol: "gamecontroller") { [weak self] in self?.panel.close(); self?.startGame() }
        b.action("Flappy Buddy", symbol: "bird") { [weak self] in self?.panel.close(); self?.startFlappy() }
        b.hint("Plays right in the menu bar · Space jumps or flaps, Esc quits")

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

    // MARK: Time

    private func timeTab(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("Focus")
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

    // MARK: More

    private func moreTab(_ width: CGFloat) -> FlippedView {
        let b = RowBuilder(width: width)
        b.header("App")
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
