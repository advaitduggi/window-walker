import AppKit
import UniformTypeIdentifiers

/// Share looks: every buddy's saved size / height / direction / per-animation looks / speeds / frame edits / event picks as one `.windowwalker-looks` file
/// (JSON), and the matching import. Paths are stored relative to the sprites folder, so a file works on another Mac that has the same packs. Only the numbers
/// travel, never any picture. Import is a merge (a buddy in the file replaces that buddy's looks; others are untouched), is checked entry by entry, skips
/// buddies that are not installed here, and can be undone once (`looksImportBackup`).
extension AppDelegate {
    static let looksFormat = "windowwalker-looks"
    /// The per-buddy preferences in the file, with the shape each value must have.
    static let looksKeys = ["spriteSettings", "variantLooks", "animSpeeds", "frameEdits", "walkFaces", "eventAnims", "userSized", "shiny", "bubbleCustom"]

    private var looksType: UTType { UTType(filenameExtension: "windowwalker-looks") ?? .json }

    private func relativeToSprites(_ path: String) -> String? {
        let root = spritesDir + "/"
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : nil
    }

    /// The export document: `{format, version, app, buddies: {relative path: {pref: value}}}`.
    func looksDocument() -> [String: Any] {
        var buddies: [String: [String: Any]] = [:]
        for key in Self.looksKeys {
            guard let all = defaults.dictionary(forKey: key) else { continue }
            for (path, value) in all {
                guard let rel = relativeToSprites(path), FileManager.default.fileExists(atPath: path) else { continue }
                buddies[rel, default: [:]][key] = value
            }
        }
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return ["format": Self.looksFormat, "version": 1, "app": v, "buddies": buddies]
    }

    func exportLooks() {
        let doc = looksDocument()
        let n = (doc["buddies"] as? [String: Any])?.count ?? 0
        NSApp.activate(ignoringOtherApps: true)
        guard n > 0 else { looksAlert("Nothing to export", "No buddy has saved looks yet."); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [looksType]
        panel.nameFieldStringValue = "WindowWalker.windowwalker-looks"
        panel.message = "Saves the looks of \(n) buddies (sizes, heights, directions, speeds, frame edits). No pictures are included."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch { looksAlert("Could not save the file", error.localizedDescription) }
    }

    func importLooks() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [looksType, .json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 8_000_000,
              let data = FileManager.default.contents(atPath: url.path) else { looksAlert("Could not read the file", "It is missing or larger than 8 MB."); return }
        guard let (mapped, skipped) = parseLooks(data) else { looksAlert("Not a looks file", "This is not a WindowWalker looks file, or it is from a newer version."); return }
        guard !mapped.isEmpty else { looksAlert("Nothing to import", skipped > 0 ? "None of its \(skipped) buddies is installed here." : "The file has no buddies."); return }
        let alert = NSAlert()
        alert.messageText = "Import looks for \(mapped.count) buddies?"
        alert.informativeText = "Their saved looks are replaced by the ones in the file" + (skipped > 0 ? " (\(skipped) buddies in the file are not installed here and are skipped)" : "") + ". You can undo this once."
        alert.addButton(withTitle: "Import"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        applyLooks(mapped)
        settingsWindow?.rebuildPage()
    }

    /// Checks the file and maps its buddies onto installed ones. nil = not a looks file. Every value is shape-checked; a bad entry is dropped, never applied.
    func parseLooks(_ data: Data) -> (buddies: [String: [String: Any]], skipped: Int)? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], root["format"] as? String == Self.looksFormat,
              let version = root["version"] as? Int, version == 1, let buddies = root["buddies"] as? [String: [String: Any]] else { return nil }
        func finite(_ d: Double) -> Bool { d.isFinite && abs(d) < 100_000 }
        func okDoubles(_ v: Any) -> Bool { (v as? [Double])?.allSatisfy(finite) == true }
        var out: [String: [String: Any]] = [:], skipped = 0
        for (rel, prefs) in buddies {
            let comps = rel.split(separator: "/")
            let full = spritesDir + "/" + rel
            guard !rel.hasPrefix("/"), !comps.contains(".."), isSpriteFile(URL(fileURLWithPath: full)), FileManager.default.fileExists(atPath: full) else { skipped += 1; continue }
            var clean: [String: Any] = [:]
            for key in Self.looksKeys {
                guard let v = prefs[key] else { continue }
                switch key {
                case "spriteSettings": if let d = v as? [String: Any], d.values.allSatisfy({ ($0 as? Double).map(finite) ?? ($0 is Bool) }) { clean[key] = d }
                case "variantLooks": if let d = v as? [String: Any], d.values.allSatisfy(okDoubles) { clean[key] = d }
                case "animSpeeds": if let d = v as? [String: Double], d.values.allSatisfy({ finite($0) && $0 > 0 }) { clean[key] = d }
                case "walkFaces": if let n = v as? Int, (0...7).contains(n) { clean[key] = n }
                case "bubbleCustom": if let a = v as? [String] { clean[key] = a }
                case "eventAnims": if let d = v as? [String: String] { clean[key] = d }
                case "userSized", "shiny": if let b = v as? Bool { clean[key] = b }
                default: if v is [String: Any] { clean[key] = v }   // frameEdits: applied through the same reader as the editor (it validates its own fields)
                }
            }
            if !clean.isEmpty { out[full] = clean }
        }
        return (out, skipped)
    }

    /// Writes the looks (after saving what they replace for Undo) and refreshes the buddy on the bar.
    func applyLooks(_ mapped: [String: [String: Any]]) {
        var backup: [String: [String: Any]] = [:], absent: [String: [String]] = [:]
        for (path, prefs) in mapped {
            for key in Self.looksKeys {   // every key is replaced, so a key the file lacks is removed (and put back by Undo)
                if let old = defaults.dictionary(forKey: key)?[path] { backup[path, default: [:]][key] = old } else { absent[path, default: []].append(key) }
            }
            for key in Self.looksKeys {
                var d = defaults.dictionary(forKey: key) ?? [:]
                d[path] = prefs[key]
                defaults.set(d, forKey: key)
            }
            // imported looks are the user's choice: a later fit must not replace them
            var auto = defaults.dictionary(forKey: "autoSized") as? [String: Bool] ?? [:]; auto[path] = nil; defaults.set(auto, forKey: "autoSized")
            if prefs["variantLooks"] != nil { markUserSized(path) }
        }
        defaults.set(["entries": backup, "absent": absent], forKey: "looksImportBackup")
        refreshAfterLooksChange(Array(mapped.keys))
    }

    var canUndoLooksImport: Bool { defaults.dictionary(forKey: "looksImportBackup") != nil }

    @discardableResult
    func undoLooksImport() -> Int {
        guard let b = defaults.dictionary(forKey: "looksImportBackup"), let entries = b["entries"] as? [String: [String: Any]] else { return 0 }
        let absent = b["absent"] as? [String: [String]] ?? [:]
        let paths = Set(entries.keys).union(absent.keys)
        for path in paths {
            for key in Self.looksKeys {
                var d = defaults.dictionary(forKey: key) ?? [:]
                d[path] = entries[path]?[key]   // nil removes it
                defaults.set(d, forKey: key)
            }
        }
        defaults.removeObject(forKey: "looksImportBackup")
        refreshAfterLooksChange(Array(paths))
        return paths.count
    }

    private func refreshAfterLooksChange(_ paths: [String]) {
        if let cur = spritePath, paths.contains(cur) {
            if let st = storedSettings(for: cur) {
                spriteHeight = CGFloat(st.size); spriteOffset = CGFloat(st.offset)
                defaults.set(st.size, forKey: "size"); defaults.set(st.offset, forKey: "offset")
            }
            reloadSprite(); installPack(cur); refresh()
        }
        SpriteCache.shared.clear()
        panel.refreshLive()
        settingsWindow?.rebuildPage()
    }

    private func looksAlert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.addButton(withTitle: "OK"); a.runModal()
    }
}
