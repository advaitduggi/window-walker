import AppKit

/// Credits for the sprite art. The pictures are NOT ours: they come from the PMD Collab "SpriteCollab" project (community artists; many are Spike Chunsoft's
/// own game art), licensed CC BY-NC 4.0 (non-commercial, appropriate credit). Nothing of it is bundled: `Scripts/fetch-pokemon.sh` downloads it to the user's own
/// sprites folder. SpriteCollab prescribes no exact credit line, only "appropriate credit" and a link to the license, so this is our wording.
/// Per-artist names come from `credits.json`, written next to the packs by `Scripts/pokemon-sprites.swift` from SpriteCollab's tracker (no network at run time).
enum Credits {
    static let repo = "https://github.com/PMDCollab/SpriteCollab"
    static let license = "https://creativecommons.org/licenses/by-nc/4.0/"
    static let creditLine = "Pokémon sprites and portraits: PMD Collab SpriteCollab and its community artists, CC BY-NC 4.0 (non-commercial use). Source: " + repo
    static let trademarkLine = "Pokémon and its characters belong to Nintendo, Creatures Inc. and GAME FREAK inc. WindowWalker is an unofficial fan project, not affiliated with them."

    /// The two credit lines as one attributed string with clickable links (the About panel and the Credits window).
    static func attributed(size: CGFloat = 11, centered: Bool = true, color: NSColor = .secondaryLabelColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle(); style.alignment = centered ? .center : .left; style.paragraphSpacing = 6
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: style]
        let s = NSMutableAttributedString(string: creditLine + "\n" + trademarkLine, attributes: base)
        for (needle, url) in [(repo, repo), ("CC BY-NC 4.0", license)] {
            let r = (s.string as NSString).range(of: needle)
            if r.location != NSNotFound, let u = URL(string: url) { s.addAttribute(.link, value: u, range: r) }
        }
        return s
    }

    private static var cache: (stamp: Date?, map: [String: [String]])?

    /// Artists credited for a Pokémon pack's sprites (from `credits.json`), nil when the buddy is not a SpriteCollab Pokémon or the file is not there.
    static func artists(forSpriteAt path: String) -> [String]? {
        guard path.hasPrefix(Pokedex.folderURL().path + "/") else { return nil }   // the owner's own pictures (Alt Pokémon ...) are not SpriteCollab's
        let name = spriteDisplayName(path)
        guard let id = Pokedex.entry(forSpriteNamed: name)?.id else { return nil }
        let file = Pokedex.folderURL().appendingPathComponent("credits.json").path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        if cache == nil || cache?.stamp != stamp {
            var map: [String: [String]] = [:]
            if let data = FileManager.default.contents(atPath: file), let j = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] { map = j }
            cache = (stamp, map)
        }
        return cache?.map[String(id)]
    }

    /// One line for the studio's right-click help on the buddy's name, "Art: A, B, +2", at most about 60 characters.
    static func artTip(for path: String?) -> String? {
        guard let path, let names = artists(forSpriteAt: path), !names.isEmpty else { return nil }
        var line = "Art: ", shown = 0
        for n in names {
            let more = names.count - shown - 1
            let candidate = line + (shown > 0 ? ", " : "") + n
            if candidate.count + (more > 0 ? 5 : 0) > 60, shown > 0 { break }
            line = candidate; shown += 1
        }
        if shown < names.count { line += ", +\(names.count - shown)" }
        return line
    }
}

/// A small window with the credit text (Settings > Credits). Built when opened, freed when closed.
final class CreditsWindowController: NSObject, NSWindowDelegate {
    static let shared = CreditsWindowController()
    private var window: NSWindow?
    func show() {
        if let w = window { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 200))
        tv.isEditable = false; tv.drawsBackground = false; tv.isSelectable = true
        tv.textContainerInset = NSSize(width: 18, height: 16)
        let body = NSMutableAttributedString(attributedString: Credits.attributed(size: 13, centered: false, color: .labelColor))
        body.append(NSAttributedString(string: "\n\nThe art is downloaded to your own Mac by Scripts/fetch-pokemon.sh and is never part of the app. Artists of a Pokémon show in the studio: right-click the name.",
                                       attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]))
        tv.textStorage?.setAttributedString(body)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 230), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Credits"; w.isReleasedWhenClosed = false; w.contentView = tv; w.delegate = self; w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { window = nil }
}
