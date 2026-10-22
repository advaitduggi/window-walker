import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var walker: Walker!
    var observing = false
    var statusItem: NSStatusItem!
    let defaults = UserDefaults.standard
    var spritePath: String?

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
                .filter { $0.pathExtension.lowercased() == "gif" }.sorted(by: byName)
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

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = pokeballIcon()
        statusItem.button?.toolTip = "WindowWalker"
        statusItem.button?.appearsDisabled = !enabled
        let menu = NSMenu()
        menu.delegate = self      // contents are built lazily when opened
        statusItem.menu = menu

        if enabled { start() }
    }

    func start() {
        if !observing {
            observing = true
            let ws = NSWorkspace.shared.notificationCenter
            for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.screensDidWakeNotification] {
                ws.addObserver(self, selector: #selector(environmentChanged), name: n, object: nil)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        syncScale()
        refresh()
    }

    /// Off means nothing is listening or running.
    func stop() {
        if observing {
            observing = false
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            NotificationCenter.default.removeObserver(self)
        }
        walker.hide()
    }

    func refresh() { if enabled { walker.layout() } }

    /// Fullscreen transitions animate, so re-check once they've settled.
    @objc func environmentChanged() {
        syncScale()
        refresh()
        for d in [0.4, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.refresh() } }
    }

    // MARK: Menu

    func menuDidClose(_ menu: NSMenu) {
        // Free the slider rows and franchise submenus with their sprite rows (plain items stay: their actions fire after close).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            for item in menu.items where item.view is SliderRowView || item.submenu != nil { menu.removeItem(item) }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ sel: Selector, on: Bool = false, key: String = "") -> NSMenuItem {
            let i = menu.addItem(withTitle: title, action: sel, keyEquivalent: key)
            i.target = self; i.state = on ? .on : .off
            return i
        }
        func addView(_ view: NSView) { let i = NSMenuItem(); i.view = view; menu.addItem(i) }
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

        let groups = spriteGroups()
        let files = groups.flatMap(\.files)
        let width = max(240, files.map { SpriteRowView.preferredWidth(for: $0.deletingPathExtension().lastPathComponent) }.max() ?? 0)

        // 1. Enabled
        add("Enabled", #selector(toggleEnabled), on: enabled)

        // 2. Sprites: one submenu per franchise, built up front (a submenu isn't rebuilt within one menu session).
        // Rows load their previews only when drawn, so unopened franchises cost nothing.
        addHeader("Pokédex")
        if files.isEmpty { menu.addItem(withTitle: "No GIFs yet", action: nil, keyEquivalent: "").isEnabled = false }
        for g in groups {
            let sub = NSMenu(title: g.name)
            for f in g.files {
                let row = NSMenuItem()
                row.view = SpriteRowView(name: f.deletingPathExtension().lastPathComponent, width: width,
                                         preview: { previewImage(for: f) }, checked: f.path == spritePath) { [weak self] in self?.useSprite(f.path) }
                sub.addItem(row)
            }
            let item = NSMenuItem(title: g.name, action: nil, keyEquivalent: "")
            item.submenu = sub
            item.state = g.files.contains { $0.path == spritePath } ? .on : .off   // marks the franchise of the active sprite
            menu.addItem(item)
        }
        prunePreviews(keeping: files)
        add("Add GIF…", #selector(addSprites))
        add("Open Sprites Folder", #selector(openFolder))

        // 3. Settings
        addHeader("Settings")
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
        add("Flip Direction", #selector(toggleFlip), on: walker.flipped)

        // 4. App
        menu.addItem(.separator())
        add("Launch at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        add("About WindowWalker", #selector(showAbout))
        add("Quit WindowWalker", #selector(NSApplication.terminate(_:)), key: "q").target = nil
    }

    @objc func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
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
        if enabled { start() } else { stop() }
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
        defaults.set(path, forKey: "sprite")
        walker.flipped = isFlipped(path)
        walker.setSprite(sp)
        refresh()
    }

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
        panel.allowedContentTypes = [.gif]
        panel.allowsMultipleSelection = true
        panel.message = "Choose animated GIFs to add to your Pokédex"
        panel.prompt = "Add"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK else { return }
        var first: String?
        for url in panel.urls {
            let dest = URL(fileURLWithPath: spritesDir).appendingPathComponent(url.lastPathComponent)
            if url.standardizedFileURL != dest.standardizedFileURL {
                try? FileManager.default.removeItem(at: dest)
                guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { continue }
            }
            if first == nil { first = dest.path }
        }
        if let first { useSprite(first) }
    }

    @objc func openFolder() { NSWorkspace.shared.open(URL(fileURLWithPath: spritesDir)) }
}
