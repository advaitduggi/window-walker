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
    let scale = NSScreen.main?.backingScaleFactor ?? 2

    func spriteFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: spritesDir), includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "gif" }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(atPath: spritesDir, withIntermediateDirectories: true)
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        let speed = CGFloat(defaults.object(forKey: "speed") as? Double ?? 20)
        spriteHeight = CGFloat(defaults.object(forKey: "size") as? Double ?? 48)
        let padding = CGFloat(defaults.object(forKey: "notchPadding") as? Double ?? 0)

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
        walker.notchPadding = padding

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = pokeballIcon()
        let menu = NSMenu()
        menu.delegate = self      // contents are built lazily when opened
        spriteMenu.delegate = self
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
        refresh()
    }

    func stop() { walker.hide() }

    func refresh() { if enabled { walker.layout() } }

    /// Fullscreen transitions animate, so re-check once they've settled.
    @objc func environmentChanged() {
        refresh()
        for d in [0.4, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.refresh() } }
    }

    // MARK: Menu

    func menuDidClose(_ menu: NSMenu) {
        guard menu !== spriteMenu else { return }   // the submenu can reopen while the main menu is still up
        notchGuide.hide(after: 0.6)
        // Free the preview rows (keep the plain items: their actions fire after close).
        DispatchQueue.main.async { [weak self] in
            guard let m = self?.spriteMenu else { return }
            for item in m.items where item.view is SpriteRowView { m.removeItem(item) }
        }
    }

    /// macOS doesn't always call `menuNeedsUpdate` again when a submenu reopens within one session.
    func menuWillOpen(_ menu: NSMenu) {
        if menu === spriteMenu, !spriteMenu.items.contains(where: { $0.view is SpriteRowView }) { buildSpriteMenu() }
    }

    func buildSpriteMenu() {
        spriteMenu.removeAllItems()
        let files = spriteFiles()
        if files.isEmpty { spriteMenu.addItem(withTitle: "No GIFs yet", action: nil, keyEquivalent: "").isEnabled = false }
        let names = files.map { $0.deletingPathExtension().lastPathComponent }
        let rowWidth = names.map { SpriteRowView.preferredWidth(for: $0) }.max() ?? 130
        for (f, name) in zip(files, names) {
            let row = SpriteRowView(name: name, width: rowWidth,
                                    preview: previewImage(for: f),
                                    checked: f.path == spritePath) { [weak self] in self?.useSprite(f.path) }
            let item = NSMenuItem()
            item.view = row
            spriteMenu.addItem(item)
        }
        prunePreviews(keeping: files)
        spriteMenu.addItem(.separator())
        for (title, sel) in [("Add GIF…", #selector(addSprites)), ("Open Sprites Folder", #selector(openFolder))] {
            spriteMenu.addItem(withTitle: title, action: sel, keyEquivalent: "").target = self
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === spriteMenu { buildSpriteMenu(); return }
        menu.removeAllItems()
        func add(_ m: NSMenu, _ title: String, _ sel: Selector, on: Bool = false, obj: Any? = nil) {
            let i = m.addItem(withTitle: title, action: sel, keyEquivalent: "")
            i.target = self; i.state = on ? .on : .off; i.representedObject = obj
        }
        add(menu, "Enabled", #selector(toggleEnabled), on: enabled)
        menu.addItem(.separator())

        let speedItem = NSMenuItem()
        (speedItem.view, speedLabel) = makeSlider("Speed", unit: "pt/s", value: Double(walker.speed), range: speedRange, action: #selector(speedChanged(_:)))
        menu.addItem(speedItem)
        let sizeItem = NSMenuItem()
        (sizeItem.view, sizeLabel) = makeSlider("Size", unit: "pt", value: Double(spriteHeight), range: sizeRange, action: #selector(sizeChanged(_:)))
        menu.addItem(sizeItem)
        if walker.hasNotch {
            let padItem = NSMenuItem()
            (padItem.view, notchLabel) = makeSlider("Notch padding", unit: "pt", value: Double(walker.notchPadding), range: notchPaddingRange, action: #selector(notchPaddingChanged(_:)))
            menu.addItem(padItem)
        }
        add(menu, "Flip Direction", #selector(toggleFlip), on: walker.flipped)

        menu.addItem(withTitle: "Sprite", action: nil, keyEquivalent: "").submenu = spriteMenu   // filled when opened

        menu.addItem(.separator())
        add(menu, "Launch at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(withTitle: "Quit WindowWalker", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
            alert.informativeText = "\(error.localizedDescription)\n\nTry moving WindowWalker.app into /Applications (run ./build.sh --install)."
            alert.runModal()
        }
    }

    @objc func toggleEnabled() {
        enabled.toggle()
        defaults.set(enabled, forKey: "enabled")
        if enabled { start() } else { stop() }
    }

    var speedLabel: NSTextField!
    var sizeLabel: NSTextField!
    var notchLabel: NSTextField!
    let notchGuide = NotchGuide()
    let spriteMenu = NSMenu()

    func makeSlider(_ title: String, unit: String, value: Double, range: ClosedRange<Double>, action: Selector) -> (NSView, NSTextField) {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 50))
        let label = NSTextField(labelWithString: "\(title): \(Int(value)) \(unit)")
        label.font = .menuFont(ofSize: 13)
        label.frame = NSRect(x: 14, y: 28, width: 192, height: 17)
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: self, action: action)
        slider.isContinuous = true
        slider.frame = NSRect(x: 14, y: 6, width: 192, height: 20)
        view.addSubview(label)
        view.addSubview(slider)
        return (view, label)
    }

    /// Apply on release so the walk isn't restarted on every drag step.
    func released() -> Bool {
        let t = NSApp.currentEvent?.type
        return t == .leftMouseUp || t == .keyDown || t == nil
    }

    @objc func notchPaddingChanged(_ slider: NSSlider) {
        notchLabel.stringValue = "Notch padding: \(Int(slider.doubleValue)) pt"
        // Live preview of the portal zone while dragging; stays until the menu closes.
        if let screen = NSScreen.screens.first, let hardware = walker.notchRange(on: screen, padding: 0) {
            notchGuide.show(hardware: hardware, padding: CGFloat(slider.doubleValue), screen: screen)
        }
        guard released() else { return }
        defaults.set(slider.doubleValue, forKey: "notchPadding")
        walker.setNotchPadding(CGFloat(slider.doubleValue))
        refresh()
    }

    @objc func sizeChanged(_ slider: NSSlider) {
        sizeLabel.stringValue = "Size: \(Int(slider.doubleValue)) pt"
        guard released() else { return }
        spriteHeight = CGFloat(slider.doubleValue)
        defaults.set(slider.doubleValue, forKey: "size")
        let sp = spritePath.flatMap { loadSprite(path: $0, scale: scale) } ?? fallbackSprite(scale: scale)
        walker.setSprite(sp)
        refresh()
    }

    @objc func speedChanged(_ slider: NSSlider) {
        speedLabel.stringValue = "Speed: \(Int(slider.doubleValue)) pt/s"
        guard released() else { return }
        defaults.set(slider.doubleValue, forKey: "speed")
        walker.setSpeed(CGFloat(slider.doubleValue))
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
        flips[path] = !(flips[path] ?? false)
        defaults.set(flips, forKey: "flips")
        walker.setFlipped(flips[path]!)
        refresh()
    }

    @objc func addSprites() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif]
        panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK else { return }
        var first: String?
        for url in panel.urls {
            let dest = URL(fileURLWithPath: spritesDir).appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil, first == nil { first = dest.path }
        }
        if let first { useSprite(first) }
    }

    @objc func openFolder() { NSWorkspace.shared.open(URL(fileURLWithPath: spritesDir)) }
}
