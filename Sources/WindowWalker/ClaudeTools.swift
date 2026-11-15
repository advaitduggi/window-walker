import AppKit

/// What Claude Code is doing with its hands right now, as far as its hooks say (PreToolUse / PostToolUse carry the tool's name).
/// The working bubble shows the matching little icon beside the spark; any other tool (or none) keeps the plain spark.
enum ClaudeTool: String, CaseIterable {
    case edit, read, search, shell, web

    /// A hook's tool name ("Edit", "Bash", ...) or one of our own names ("edit", "shell", ...). Unknown tools give nil.
    init?(_ name: String) {
        switch name.lowercased() {
        case "edit", "write", "multiedit", "notebookedit": self = .edit
        case "read": self = .read
        case "search", "grep", "glob": self = .search
        case "shell", "bash", "bashoutput", "killshell": self = .shell
        case "web", "webfetch", "websearch": self = .web
        default: return nil
        }
    }
}

extension Bubble {
    /// Two 6x6 frames per tool (they alternate while Claude works, like the spark's pulse). `.` is the bubble's white.
    private static let toolIcons: [ClaudeTool: [[String]]] = [
        .edit: [["...##.", "..#yy#", ".#yy#.", "#yy#..", "#y#...", "##...."],      // a pencil, then the line it writes
                ["...##.", "..#yy#", ".#yy#.", "#yy#..", "#y#...", "##.###"]],
        .read: [["######", "#.#..#", "#.#..#", "#.#..#", "#.#..#", "######"],      // a book, its page turning
                ["######", "#..#.#", "#..#.#", "#..#.#", "#..#.#", "######"]],
        .search: [[".###..", "#...#.", "#...#.", "#...#.", ".####.", "....##"],   // a magnifier with a glint
                  [".###..", "#.b.#.", "#...#.", "#...#.", ".####.", "....##"]],
        .shell: [["######", "#kkkk#", "#.kkk#", "#k.kk#", "#.kkk#", "######"],    // a terminal prompt, then its cursor
                 ["######", "#kkkk#", "#.kkk#", "#k.kk#", "#.k..#", "######"]],
        .web: [[".bbbb.", "b.bb.b", "bbbbbb", "bbbbbb", "b.bb.b", ".bbbb."],       // a globe, turning
               [".bbbb.", "bb..bb", "bbbbbb", "bbbbbb", "bb..bb", ".bbbb."]],
    ]
    private static var toolCache: [String: BubbleArt] = [:]

    /// The working bubble for a tool: the spark on the left, the tool's icon on the right. `frame` 0 or 1.
    static func claudeTool(_ tool: ClaudeTool, _ frame: Int) -> BubbleArt? {
        let key = tool.rawValue + String(frame & 1)
        if let hit = toolCache[key] { return hit }
        guard let icon = toolIcons[tool]?[frame & 1], let made = art(scene([(sparkTiny, 0, 1), (icon, 8, 2)])) else { return nil }
        toolCache[key] = made
        return made
    }
}
