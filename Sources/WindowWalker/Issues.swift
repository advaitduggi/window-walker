import AppKit

/// Something that went wrong or hurt (a failed build, a drive pulled out, a hot Mac, low disk, a force push). The buddy reacts with its
/// hurt or pain art; the issue also puts a tiny "!" on the menu bar pokéball until you open the panel, where it is listed as a card with the
/// details. Event-driven: raised by the same events that make the buddy react, kept in memory only, forgotten after a day.
struct Issue: Equatable {
    let id = UUID()
    let title: String
    let detail: String
    let symbol: String
    let date = Date()
}

extension AppDelegate {
    static let issueLimit = 6

    /// Records an issue (a repeat of the same title replaces the older one) and lights the "!" on the ball.
    func raiseIssue(_ title: String, _ detail: String, symbol: String = "exclamationmark.triangle.fill") {
        issues.removeAll { $0.title == title }
        issues.insert(Issue(title: title, detail: detail, symbol: symbol), at: 0)
        if issues.count > Self.issueLimit { issues.removeLast(issues.count - Self.issueLimit) }
        issuesUnseen = true
        updateIcon()
        panel.refreshLive()
    }

    func dismissIssue(_ id: UUID) {
        issues.removeAll { $0.id == id }
        if issues.isEmpty { issuesUnseen = false }
        updateIcon()
        panel.reload()
    }

    func clearIssues() { issues = []; issuesUnseen = false; updateIcon(); panel.reload() }

    /// The panel opened: the "!" has done its job (the cards stay until dismissed).
    func markIssuesSeen() {
        issues.removeAll { Date().timeIntervalSince($0.date) > 86_400 }
        guard issuesUnseen else { return }
        issuesUnseen = false
        updateIcon()
    }
}

/// One issue as a card in the panel: a red symbol tile, the title, what happened and a small ✕ to dismiss it.
final class IssueRowView: NSView {
    static let height: CGFloat = 62
    override var isFlipped: Bool { true }
    private let issue: Issue
    private let onDismiss: () -> Void

    init(issue: Issue, width: CGFloat, onDismiss: @escaping () -> Void) {
        self.issue = issue; self.onDismiss = onDismiss
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        let tile = NSView(frame: NSRect(x: 20, y: 11, width: 36, height: 36))
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 10
        tile.layer?.cornerCurve = .continuous
        tile.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.12).cgColor
        let img = NSImageView(frame: tile.bounds)
        img.image = NSImage(systemSymbolName: issue.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold).applying(.init(paletteColors: [.systemRed])))
        img.imageScaling = .scaleNone
        tile.addSubview(img)
        addSubview(tile)
        let name = NSTextField(labelWithString: issue.title)
        name.font = .systemFont(ofSize: 14, weight: .semibold)
        name.textColor = Theme.ink
        name.lineBreakMode = .byTruncatingTail
        name.frame = NSRect(x: 66, y: 9, width: width - 66 - 52, height: 18)
        let detail = NSTextField(labelWithString: issue.detail)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = Theme.inkSoft
        detail.lineBreakMode = .byTruncatingTail
        detail.frame = NSRect(x: 66, y: 28, width: width - 66 - 52, height: 15)
        [name, detail].forEach { $0.autoresizingMask = [.width]; addSubview($0) }
        let close = CircleButton(symbol: "xmark", label: "Dismiss") { [weak self] in self?.onDismiss() }
        close.frame.origin = NSPoint(x: width - 20 - CircleButton.size, y: (Self.height - CircleButton.size) / 2)
        close.autoresizingMask = [.minXMargin]
        addSubview(close)
        setAccessibilityElement(true)
        setAccessibilityLabel("\(issue.title). \(issue.detail)")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Theme.paintCard(in: bounds.insetBy(dx: 10, dy: 3), fill: NSColor.systemRed.withAlphaComponent(0.06),
                        stroke: NSColor.systemRed.withAlphaComponent(0.28), radius: 12)
    }
}
