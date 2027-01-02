import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    var walker: Walker!
    var observing = false
    var statusItem: NSStatusItem!
    let defaults = UserDefaults.standard
    var spritePath: String?
    var shinyNow = Set<String>()                 // lucky shinies of this session (not saved)
    var luckyPending = false                      // a lucky shiny waits for its sparkle
    var shinyRandom: (Int) -> Int = { Int.random(in: 0..<$0) }   // injectable, so a test can force or deny the roll
    var termSource: DispatchSourceSignal?
    var napEnabled = true
    var napStart = 0.0      // bedtime, hours since midnight (default midnight)
    var napEnd = 6.0        // wake time (default 6 am); may be earlier than bedtime (e.g. 22:00 to 7:00)
    var nightTimer: DispatchSourceTimer?
    var menuOpen = false
    let reactions = Reactions()
    var musicCoverPop = true   // a small pop of the cover (with a hop) when the song changes
    var musicCover = false   // "Album cover in bubble" switch
    var lastPopID: String?, lastPopAt: CFTimeInterval = 0, currentSongID: String?   // the song-change funnel (see `trackChanged`)
    var songPending: DispatchWorkItem?, songForget: DispatchWorkItem?
    var reactMusic = true, reactBattery = true, reactLock = true, reactCurious = true   // "Reactions" switches
    var reactClaude = true, reactMeeting = true, reactOffline = true, reactCalendar = false
    var wardrobeOn = false
    var homeSprite: String?                 // your usual buddy; the Wardrobe swaps away from it and back
    var wardrobeWork: DispatchWorkItem?
    #if SELFTEST
    var testDisplay: String?
    #endif
    var lastDisplayID: String?              // the main display the look profile was last reconciled for
    var wardrobeDelay: TimeInterval = 0.5   // a pause so Cmd-Tabbing through apps doesn't spam swaps
    var lastApp: (id: String, name: String)?
    let offlineWatcher = OfflineWatcher()
    var offline = false
    var offlineSince: Date?
    var offlineNotice: DispatchWorkItem?
    var offlineDelay: TimeInterval = 3      // a Wi-Fi blip shorter than this stays quiet
    let calendar = CalendarHeadsUp()
    var calendarLeadMinutes = 5.0
    var upcoming: CalendarHeadsUp.Upcoming?
    lazy var wild = WildController(app: self)   // wild Pokémon that turn up on the bar
    var focusPhase = FocusPhase.idle { didSet { wild.changed() } }
    var focusEnds: Date?
    var focusTimer: DispatchSourceTimer?
    var focusMinutes = 25.0, breakMinutes = 5.0, focusNap = true
    var focusNapping = false                // the break nap is ours (so ending it also ends forcedNap)
    var focusUnit: TimeInterval = 60        // seconds per "minute" (the self-test shortens it)
    var spaceCheckToken = 0
    var meeting = false               // camera or microphone in use: the sprite hides (Meeting mode)
    let presence = Presence()

    // Claude Code: hooks call windowwalker://claude/<state>?session=<id>. Sessions are tracked separately so several can
    // run at once: any waiting > any working > any just-finished.
    struct ClaudeSession { var state: Walker.ClaudeMood; var at: Date; var tracked = false; var tool: ClaudeTool? = nil }   // tracked: backed by Claude's own registry, ends when it says so
    var claudeSessions: [String: ClaudeSession] = [:]
    var diffTotals: [String: (Int, Int)] = [:]   // per session: lines added / removed in the repo at the last Stop
    var contextLevels: [String: Int] = [:]   // per session: 0 fine, 1 past 80% of the context window, 2 past 92%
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
    // Build buddy: the zsh hook calls windowwalker://build/<state>?tool=<tool>&id=<shell pid>; see BuildBuddy.swift.
    var reactBuild = true
    var reactGit = true   // Git buddy (GitBuddy.swift): windowwalker://git/<ok|fail|conflict>?kind=<push|pull|...>
    var reactTrail = true
    var tasks: [String: TaskItem] = [:]
    var finishingLanes: [String: Bool] = [:]   // lanes that just ended, shown a moment in green / red
    var taskTimer: DispatchSourceTimer?
    var taskTTL: TimeInterval = 3600
    var notchPortal = true   // jump through the notch like a portal instead of walking behind it
    // Mac awareness (Awareness.swift)
    let awareness = Awareness()
    var reactAudio = true, reactDrives = true, reactDisplays = true, reactStrain = true, reactLowPower = true, reactScreenshot = false
    var reactDownloads = false, reactDisk = true, reactGreet = true, reactPet = true, reactGifts = true
    var lockedAt: Date?
    var fitFlags: [String: [String: Bool]] = [:]; var lowFlags: [String: [String: Bool]] = [:]; var solveVia: [String: [String: (String, Double)]] = [:]; let fitFlagsLock = NSLock()   // see `smartLooks`
    var petMonitor: Any?, petTimer: DispatchSourceTimer?, lastPet = Date.distantPast
    var reactBt = true, reactAirDrop = false, reactRecorders = true, reactUSB = true, reactLong = true, reactTrophies = true
    var trophyShown: String?
    var reactHaptics = true   // a tap on the trackpad for the moments that matter (Haptics.swift, Looks.swift)
    var strain: (thermal: ProcessInfo.ThermalState, memory: MemoryLevel) = (.nominal, .normal)
    lazy var settingsWindow: SettingsWindowController? = SettingsWindowController(app: self)
    func openSettings(page: String? = nil) { panel.close(); settingsWindow?.show(page: page) }
    let sampler = SystemSampler()   // CPU / memory / network history for the metrics card (Metrics.swift)
    var metricsTimer: Timer?
    var metricsEvery = 1
    var screensAsleep = false, screensaverOn = false   // the display is off / the screen saver runs: nothing is looking, so the charts' sampler rests
    var metricsTick: (() -> Void)?
    var autoSyncWork: DispatchWorkItem?
    var autoSync = true             // lines every animation up with the walk automatically (LookSolver), see autoSyncLooks
    var resyncRunning = false, resyncCancel = false, resyncCovered: Set<String> = []   // a re-sync is under way (Resync.swift)
    var resyncProgress: (done: Int, total: Int, name: String)?
    var resyncMessage = ""
    var resyncStatus: ((String) -> Void)?   // the studio's status line follows a re-sync it started
    var overlapMeaningChanged = false   // the first refit after the overlap rule changed says so once (the saved slider value now means a share of height)
    var topMargin = 1.5     // points the head stays under the bar's top edge when the app sizes a buddy
    var maxOverlap = 0.10   // how far the bottom edge may hang below the yellow line when the app sizes a buddy (a fraction of its drawn height)
    var fitReport: [String: String] = [:]   // the last auto-fit per buddy, for the self-test
    var lastBarPt = LookSolver.barPt
    var resyncHint: HintRowView?   // the open panel's progress line
    var syncMatched = 0, syncKept = 0   // looks the last Sync replaced / left as the user's
    var ensuring: Set<String> = []   // buddies whose first-open solve is running (ensureLooks)
    var smartIntegration = true     // pictures of a buddy's animations are matched up once per buddy (SmartIntegration.swift)
    var walkFacing = 2              // the walking art's facing (see walkArt)
    var issues: [Issue] = []        // what hurt lately (Issues.swift)
    var issuesUnseen = false        // the "!" on the ball
    var strainCause: StrainCause?   // what is heating the Mac / eating its memory (StrainCause.swift)
    var lastCauseScan = Date.distantPast
    var lowPower = false
    var lastStrainBubble = Date.distantPast
    var lastSay = Date.distantPast
    var builds: [String: (tool: BuildTool, at: Date)] = [:]   // running builds by shell id
    var buildTimer: DispatchSourceTimer?
    var buildTTL: TimeInterval = 1200   // a build with no verdict this long (shell closed mid-build) is given up on
    var claudeWorkingTTL: TimeInterval = 150    // no event for this long while "working" (e.g. Ctrl-C sends no Stop): give up
    var claudeWaitingTTL: TimeInterval = 900
    var lastTrophyAt: Date?           // a trophy was earned (the next ball is a Master Ball for a while)
    var lastLongFocusAt: Date?        // a Focus of 25 minutes or more ended (a Great Ball for a while)
    var locked = false { didSet { wild.changed() } }                // the screen is locked: the sprite sleeps (when Sleep on Lock is on)
    var powerInfo: PowerInfo?
    var stayAwakeOn = false               // the real SleepDisabled state, read from `pmset -g` (never stored)
    var stayAwakeByUs = false             // this session turned it on (so quitting turns it off)
    var stayAwakePermitted = false        // `sudo -n` has worked this session
    var stayAwakeBusy = false
    var stayAwakeUnavailable = false
    var stayAwakeCapTimer: DispatchSourceTimer?   // one one-shot while it is on by us (the time cap)
    var iconState = BallState.home
    #if SELFTEST
    var selfTestSource: DispatchSourceSignal?
    #endif
    var lastCurious = Date.distantPast
    var panelFilter: String?                      // the franchise chip chosen in the buddy picker (nil = the active buddy's franchise)
    lazy var panel = PanelController(app: self)
    var forcedNap = false   // "Take a Nap": sleeps until Wake Up, whatever the time

    func isFlipped(_ path: String?) -> Bool {
        guard let path else { return false }
        if let s = storedSettings(for: path) { return s.flip }
        return (defaults.dictionary(forKey: "flips") as? [String: Bool])?[path] ?? false
    }
    var enabled = true
    var scale = NSScreen.screens.first?.backingScaleFactor ?? 2

    /// A franchise: a sub-folder of the sprites folder. GIFs sitting loose in the folder go under "Other".
    struct SpriteGroup { let name: String; let files: [URL] }

    /// The scan is cached until the sprites folder or one of its franchise folders changes (their modification times), because a
    /// library of a thousand packs is a thousand directory listings and this is asked for by every page of the panel.
    private static var groupCache: (stamp: [String: TimeInterval], groups: [SpriteGroup])?

    func spriteGroups() -> [SpriteGroup] {
        let fm = FileManager.default
        func isDir(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        func items(in dir: URL) -> [URL] { (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] }
        func mtime(_ u: URL) -> TimeInterval { ((try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0 }
        let root = URL(fileURLWithPath: spritesDir)
        let top = items(in: root)
        let folders = top.filter(isDir)
        var stamp: [String: TimeInterval] = [root.path: mtime(root)]
        for d in folders { stamp[d.path] = mtime(d) }
        if let c = Self.groupCache, c.stamp == stamp { return c.groups }

        func byName(_ a: (String, URL), _ b: (String, URL)) -> Bool { a.0.localizedCaseInsensitiveCompare(b.0) == .orderedAscending }
        /// The buddies in a folder: its sprite files, plus any sub-folder that is a sprite pack (listed once, by its walk picture).
        /// Names are worked out once, before sorting (asking the disk inside the comparator was the slow part).
        func gifs(in all: [URL]) -> [URL] {
            var named: [(String, URL)] = all.filter(isSpriteFile).map { (spriteDisplayName($0.path), $0) }
            for d in all.filter(isDir) where d.lastPathComponent != "shiny" { if let w = packWalk(in: d) { named.append((d.lastPathComponent, w)) } }
            return named.sorted(by: byName).map(\.1)
        }
        var groups: [SpriteGroup] = []
        let loose = gifs(in: top)
        for dir in folders.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            if dir.lastPathComponent == "shiny" || packWalk(in: dir) != nil { continue }   // a pack sitting directly in the sprites folder: already in `loose`
            let files = gifs(in: items(in: dir))
            if !files.isEmpty { groups.append(SpriteGroup(name: dir.lastPathComponent, files: files)) }
        }
        if !loose.isEmpty { groups.append(SpriteGroup(name: "Other", files: loose)) }
        Self.groupCache = (stamp, groups)
        let keep = groups.flatMap(\.files)
        DispatchQueue.global(qos: .utility).async { prunePreviews(keeping: keep) }   // once per change, off the main thread
        return groups
    }

    func spriteFiles() -> [URL] { spriteGroups().flatMap(\.files) }

    /// Every other animation of a pack (`anims/<Name>.gif`): name -> file. Empty for a plain sprite.
    func packExtras(for path: String?) -> [String: String] {
        guard let path, !packVariants(of: path).isEmpty else { return [:] }
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("anims")
        var out: [String: String] = [:]
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] where isSpriteFile(f) {
            out[f.deletingPathExtension().lastPathComponent] = f.path
        }
        return out
    }

    /// The size and stand height a variation was given in the settings studio (the buddy's own when it has none): the bar shows every
    /// animation at exactly these.
    func variantMetrics(_ path: String?, _ key: String) -> (size: CGFloat, offset: CGFloat) {
        if let d = variantLooks(for: path)[key], d.count >= 2 { return (CGFloat(d[0]), CGFloat(d[1])) }
        return (spriteHeight, spriteOffset)
    }

    /// Hands the walker the pack's art loaders (moods and the extra animations).
    func installPack(_ path: String?) {
        SpriteCache.shared.clear()
        walker.packLoader = packLoader(for: path)
        walker.linkProvider = { [weak self] key in self?.smartIntegration == true ? self?.smartLink(path, key) : nil }   // the data always exists; the switch gates the hand-over
        walker.bubbleProvider = { [weak self] key in
            guard let self, self.bubbleCustomKeys(path).contains(key), let d = self.variantLooks(for: path)[key], d.count > 6 else { return nil }   // only a variation whose bubble the user changed keeps its own; the rest follow the bar
            return (CGFloat(d[2]), CGFloat(d[3]), CGFloat(d[4]), d[6] > 0)
        }
        walker.eventChoice = { [weak self] id in self?.eventChoices(for: path)[id] }
        walker.canvasWidth = canvasWidth(for: path)?.width ?? 0
        scheduleCanvasWidth(path)   // a no-op while nothing that shapes the pictures has changed since the last time
        walker.metricsProvider = { [weak self] key in self?.variantMetrics(path, key) ?? (spriteHeight, spriteOffset) }
        let extras = packExtras(for: path)
        walker.extraNames = extras.keys.sorted()
        walker.extraLoader = { [weak self] name in
            guard let self, let p = extras[name] else { return nil }
            return self.extraSprite(path ?? "", name, file: p)
        }
        prewarmVariants(path)
    }

    /// One extra animation of a pack as the bar plays it: its file at the size the studio gave "x:<name>", with the saved edits, shift and speed.
    /// The one place the bar loads an extra (and the fit audit reads it from here).
    func extraSprite(_ path: String, _ name: String, file: String) -> Sprite? {
        withSpeed(SpriteCache.shared.sprite(path: file, scale: scale, height: variantMetrics(path, "x:" + name).size), path, "x:" + name)
    }

    /// Decodes, in the background, the animations the buddy is likely to play next (its feelings, the usual gestures and anything picked in Events),
    /// so the switch from the walk to one of them is instant instead of waiting for a decode on the main thread.
    func prewarmVariants(_ path: String?) {
        guard let path else { return }
        let variants = packVariants(of: path)
        guard !variants.isEmpty else { return }
        // Only what an event of this buddy would really play: its pick in Events, else the usual one (the first gesture it has, the mood art).
        let extras = packExtras(for: path), picks = eventChoices(for: path)
        var keys = Set<String>()
        func usual(_ event: String, _ fallback: [String]) {
            if let k = picks[event] { keys.insert(k); return }
            if let k = fallback.first(where: { $0.hasPrefix("x:") ? extras[String($0.dropFirst(2))] != nil : variants[PackState(rawValue: $0) ?? .walk] != nil }) { keys.insert(k) }
        }
        usual("done", ["x:Roar", "x:Attack", "x:Strike", "cheer"]); usual("waiting", ["idle"]); usual("success", ["cheer"]); usual("failure", ["sad"])
        usual("trouble", ["pain", "sad"]); usual("notice", ["cheer"]); usual("wake", ["cheer"]); usual("stops", ["idle"])
        var list: [(path: String, scale: CGFloat, height: CGFloat)] = []
        for k in keys.sorted() {
            if k.hasPrefix("x:") { if let f = extras[String(k.dropFirst(2))] { list.append((f, scale, variantMetrics(path, k).size)) } }
            else if let st = PackState(rawValue: k), let p = variants[st] {
                list.append((variantArt(path, k, p, fallback: st == .idle ? idleArt(p) : p).file, scale, variantMetrics(path, k).size))
            }
        }
        SpriteCache.shared.warm(list)
    }

    /// For a sprite pack: loads its art for a mood at the current size (nil for an ordinary sprite).
    func packLoader(for path: String?) -> ((PackState) -> Sprite?)? {
        guard let path else { return nil }
        let variants = packVariants(of: path)
        guard !variants.isEmpty else { return nil }
        return { [weak self] state in
            guard let self, let p = variants[state] else { return nil }
            let shown = state == .walk ? self.walkArt(p) : self.variantArt(path, state.rawValue, p, fallback: state == .idle ? self.idleArt(p) : p).file
            return self.withSpeed(SpriteCache.shared.sprite(path: shown, scale: self.scale, height: state == .walk ? spriteHeight : self.variantMetrics(path, state.rawValue).size), path, state.rawValue, file: shown)
        }
    }

    /// Which way the walking art faces on the bar: 2 = the usual side view, other values pick the pack's angled walk art (`angles/walk-<row>.gif`).
    /// Only the walk picture is turned; every other animation keeps its angle.
    func walkArt(_ path: String) -> String {
        guard walkFacing != 2, !packVariants(of: path).isEmpty else { return path }
        let f = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles/walk-\(walkFacing).gif").path
        return FileManager.default.fileExists(atPath: f) ? f : path
    }

    /// The idle picture in the same facing as the walking art (so a buddy that stops keeps looking the same way).
    func idleArt(_ idle: String) -> String {
        guard walkFacing != 2 else { return idle }
        let f = URL(fileURLWithPath: idle).deletingLastPathComponent().appendingPathComponent("angles/idle-\(walkFacing).gif").path
        return FileManager.default.fileExists(atPath: f) ? f : idle
    }

    // MARK: Per-animation speed (set in the settings preview, applied to the buddy on the bar)

    /// The saved speed of each animation of a Pokémon (key: a mood's name, or "x:<Extra>"; 1 = as drawn).
    func animationSpeeds(for path: String?) -> [String: Double] {
        guard let path, let all = defaults.dictionary(forKey: "animSpeeds") as? [String: [String: Double]] else { return [:] }
        return all[path] ?? [:]
    }

    /// The sprite with its frame delays divided by that animation's saved speed (a slower animation has longer delays).
    /// The file a standing animation should show for the direction chosen for it in the studio (`variantLooks` facing: row 0-7, 2 = the
    /// usual side view, 6 = its mirror): the pack's `angles/<animation>-<row>.gif` when it exists, else the opposite row's file (to be
    /// mirrored), else the plain art. `mirror` says the picture must be flipped to look that way.
    /// The direction every animation starts in, for every buddy: facing forward = right. The right-hand 3/4 view (row 1, down-right) when the pack has that
    /// art (its own file, or the left 3/4 view row 7 mirrored: packs draw only that one for most moods), else the plain right side view (row 2). A picture
    /// with no angled art (extras, plain GIFs) is already right-facing. This is the one place the editor, the bar, Sync and the pack metadata take it from.
    func defaultRow(_ path: String?, _ key: String = "walk") -> Int {
        guard let path, !key.hasPrefix("x:"), !packVariants(of: path).isEmpty else { return 2 }
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
        for r in [1, 7] where FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(key)-\(r).gif").path) { return 1 }
        return 2
    }
    /// The row an animation shows in when the studio holds no direction for it: the default, mirrored on a buddy that walks flipped.
    func startRow(_ path: String?, _ key: String) -> Int {
        let r = defaultRow(path, key)
        return isFlipped(path) ? StageView.mirrorRow(r) : r
    }

    func variantArt(_ path: String, _ key: String, _ file: String, fallback: String) -> (file: String, mirror: Bool) {
        let saved = variantLooks(for: path)[key]
        if saved == nil, defaultRow(path, key) == 2 { return (fallback, key == "sleep") }   // the plain sleep picture is drawn facing left: forward is its mirror
        let face = saved.map { $0.count > 5 ? Int($0[5]) : 2 } ?? startRow(path, key)
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles")
        func angled(_ r: Int) -> String? { let f = dir.appendingPathComponent("\(key)-\(r).gif").path; return FileManager.default.fileExists(atPath: f) ? f : nil }
        if face == 2 { return (file, key == "sleep") }
        if let own = angled(face) { return (own, false) }
        let m = [0: 0, 1: 7, 2: 6, 3: 5, 4: 4, 5: 3, 6: 2, 7: 1][face] ?? face
        if m != face, let twin = angled(m) { return (twin, true) }
        return (file, Self.plainMirror(key, face))
    }

    /// Whether the plain (side-view) picture of an animation must be mirrored to face `face`. Every picture is drawn facing right, except the sleeping
    /// ones, which lie facing left: so Sleep's forward (row 2) is its mirror and row 6 is the picture as drawn. The studio's red knob and the bar agree.
    static func plainMirror(_ key: String, _ face: Int) -> Bool { key == "sleep" ? face != 6 : face == 6 }

    /// The picture flipped left to right.
    static func mirrored(_ img: CGImage) -> CGImage {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.translateBy(x: CGFloat(img.width), y: 0); ctx.scaleBy(x: -1, y: 1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage() ?? img
    }

    func withSpeed(_ sprite: Sprite?, _ path: String, _ key: String, file: String? = nil, padTo probe: CGFloat? = nil) -> Sprite? {
        guard var sp = sprite else { return sprite }
        // Room at the sides first: a picture that is shifted, scaled up or edited moves inside a canvas as wide as the buddy's working width (`canvasWidth`),
        // so nothing is cut at its own edge. (`probe` is the audit's / the width worker's own wide canvas.)
        let editKey = file.map { Self.editKey(key, file: $0) } ?? key
        let shifted = (variantLooks(for: path)[key].map { $0.count > 7 && $0[7] != 0 } ?? false)
        if let probe { sp = sp.widened(to: probe) }
        else if let w = canvasWidth(for: path)?.width, shifted || frameEdit(path, editKey) != nil { sp = sp.widened(to: w) }
        sp = applyFrameEdit(sp, path: path, key: editKey)   // the edit made on the very art file shown (per direction)   // the user's picture edits first, then the speed
        // A standing animation turned in the studio: the bar flips the whole buddy when it walks flipped, so the pictures are mirrored only when
        // what the animation needs (its mirrored twin's art, or the plain mirrored side view) and the bar's flip disagree.
        if key != "walk", key == "sleep" || variantLooks(for: path)[key] != nil, variantArt(path, key, path, fallback: path).mirror != (walker?.flipped ?? isFlipped(path)) { sp.frames = sp.frames.map(Self.mirrored) }
        // The sideways shift (dragged in the studio, or worked out by Sync) comes AFTER the mirror: the studio places the picture in screen space, so
        // the shift must move the mirrored picture. The walker then flips the whole layer when the buddy walks flipped, which would mirror the shift
        // too, so it is negated here: the same look gives the same picture on the bar and in the studio, mirrored art or not, flipped walk or not.
        if let d = variantLooks(for: path)[key], d.count > 7, d[7] != 0 {
            let f = sp.layerWidth.map { Double(sp.size.width / $0) } ?? 1
            sp.frames = sp.frames.map { FrameEdit.adjusted($0, [1, ((walker?.flipped ?? isFlipped(path)) ? -d[7] : d[7]) * f, 0]) }
        }
        guard let v = animationSpeeds(for: path)[key], v > 0, v != 1 else { return sp }
        sp.delays = sp.delays.map { $0 / v }
        return sp
    }

    /// The preview's Save button: the Pokémon shown, the walking angle (if it was turned) and the animation speeds go to the real buddy.
    func savePreview(path: String, facing: Int?, speeds: [String: Double], bubble: (CGFloat, CGFloat)? = nil, bubbleScale: CGFloat? = nil, size: CGFloat? = nil, offset: CGFloat? = nil, bubbleFlip: Bool? = nil) {
        var all = defaults.dictionary(forKey: "animSpeeds") as? [String: [String: Double]] ?? [:]
        all[path] = speeds.filter { $0.value != 1 }
        defaults.set(all, forKey: "animSpeeds")
        if let facing {
            walkFacing = facing; defaults.set(facing, forKey: "walkFacing")
            var faces = defaults.dictionary(forKey: "walkFaces") as? [String: Int] ?? [:]; faces[path] = facing; defaults.set(faces, forKey: "walkFaces")
        }
        if let b = bubble {
            walker.bubbleDX = b.0; walker.bubbleDY = b.1; walker.bubblesMoved()
            defaults.set(Double(b.0), forKey: "bubbleX"); defaults.set(Double(b.1), forKey: "bubbleY")
        }
        if let f = bubbleFlip { walker.bubbleFlip = f; defaults.set(f, forKey: "bubbleFlip"); walker.bubblesMoved(); walker.restartWalk() }
        if let sc = bubbleScale {
            walker.bubbleScale = sc; defaults.set(Double(sc), forKey: "bubbleScale")
            walker.restartWalk()   // the bubbles showing are rebuilt at the new size
        }
        if path != spritePath { useSprite(path) }      // a new pick loads the new angle and speeds itself
        else { reloadSprite(); installPack(path) }     // the same one: reload it with them
        if path == spritePath {
            if let size { setSize(Double(size)) }
            if let offset { setOffset(Double(offset)) }
        } else if size != nil || offset != nil {   // not the one on the bar: remember them for that buddy
            var all = defaults.dictionary(forKey: "spriteSettings") as? [String: [String: Any]] ?? [:]
            var st = storedSettings(for: path) ?? SpriteSettings(speed: Double(walker.speed), size: defaultSize, offset: 0, animation: animationRate, flip: false, wander: false)
            if let size, abs(Double(size) - st.size) > 0.05 { markUserSized(path) }
            if let offset, abs(Double(offset) - st.offset) > 0.05 { markUserSized(path) }
            if let size { st.size = Double(size) }
            if let offset { st.offset = Double(offset) }
            all[path] = st.dictionary; defaults.set(all, forKey: "spriteSettings")
        }
        integrateSmart(path, force: true)   // the sprite was altered: line its animations up again
        refresh()
        panel.refreshLive()
    }

    /// Size, height and bubble kept for each variation (animation) of a buddy: `[key: [size, height, bubbleX, bubbleY, bubbleScale, facing]]`.
    /// The direction (turntable row) the bar really shows this buddy's walk in: its walking art's facing, mirrored when it walks flipped.
    func walkRow(for path: String?) -> Int {
        guard let path else { return 2 }
        if path == spritePath { return isFlipped(path) ? StageView.mirrorRow(walkFacing) : walkFacing }
        if let d = variantLooks(for: path)["walk"], d.count > 5 { return Int(d[5]) }   // the direction saved in the studio is already the row shown
        let face = (defaults.dictionary(forKey: "walkFaces") as? [String: Int])?[path] ?? defaultRow(path)
        return isFlipped(path) ? StageView.mirrorRow(face) : face
    }
    /// The walking art's facing a buddy should have when it comes to the bar (nil = none saved): its own record, else worked out from the studio's saved walk direction.
    func storedWalkFacing(_ path: String) -> Int? {
        if let f = (defaults.dictionary(forKey: "walkFaces") as? [String: Int])?[path] { return f }
        guard let d = variantLooks(for: path)["walk"], d.count > 5 else { return nil }
        let row = Int(d[5])
        let own = row == 2 || FileManager.default.fileExists(atPath: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("angles/walk-\(row).gif").path)
        return own ? row : StageView.mirrorRow(row)
    }
    func variantLooks(for path: String?) -> [String: [Double]] {
        guard let path, let all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] else { return [:] }
        return (all[path] ?? [:]).filter { $0.value.count >= 5 }
    }
    func setVariantLook(path: String, key: String, values: [Double]) {
        var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
        all[path, default: [:]][key] = values
        defaults.set(all, forKey: "variantLooks")
        scheduleCanvasWidth(path)
        if path == spritePath { walker.metricsChanged() }   // whatever the bar cached at the old numbers goes
    }

    /// The occasion's ball: purple (Master Ball) within 15 minutes of a new trophy, blue (Great Ball) within 30 minutes of a long Focus (25 min or more).
    func currentBallKind() -> BallLogo.Kind {
        let now = Date()
        if let t = lastTrophyAt, now.timeIntervalSince(t) < 15 * 60 { return .master }
        if let f = lastLongFocusAt, now.timeIntervalSince(f) < 30 * 60 { return .great }
        return .poke
    }

    /// One-time cleanup (v2 of the direction rule): looks the app wrote itself while directions defaulted to the 3/4 view looking left are dropped so they are
    /// solved again for the forward-facing default; a buddy with no saved walk direction takes the default for its pack.
    func migrateDirections() {
        guard !defaults.bool(forKey: "directionsV2") else { return }
        defaults.set(true, forKey: "directionsV2")
        if let auto = defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]] {
            var all = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
            for (p, keys) in auto { for (k, v) in keys where all[p]?[k] == v { all[p]?[k] = nil } }
            defaults.set(all, forKey: "variantLooks")
        }
        defaults.removeObject(forKey: "autoLooks")
        if defaults.object(forKey: "walkFaces") == nil, let p = spritePath ?? (defaults.string(forKey: "sprite")) { walkFacing = defaultRow(p); defaults.set(walkFacing, forKey: "walkFacing") }
    }

    func setWalkFacing(_ f: Int) {
        walkFacing = ((f % 8) + 8) % 8
        defaults.set(walkFacing, forKey: "walkFacing")
        reloadSprite()
    }

    /// Re-decodes the current sprite (size or display scale changed).
    func reloadSprite() {
        walker.setSprite(spritePath.flatMap { p in withSpeed(loadSprite(path: walkArt(p), scale: scale), p, "walk", file: walkArt(p)) } ?? fallbackSprite(scale: scale))
    }

    /// The sprite is decoded for one backing scale, so redo it if the primary display's scale changed.
    func syncScale() {
        let s = NSScreen.screens.first?.backingScaleFactor ?? 2
        guard s != scale else { return }
        scale = s
        reloadSprite()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        #if SELFTEST
        if UserDefaults.standard.bool(forKey: "debugHud") { DispatchQueue.main.async { [weak self] in if let self { DebugHud.setOn(true, walker: self.walker) } } }
        #endif
        // Alerts, the Cmd-Tab list and the Dock all use the pokéball, even when run outside a finished bundle.
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let img = NSImage(contentsOf: url) { NSApp.applicationIconImage = img }
        else if let ball = BallLogo.color { NSApp.applicationIconImage = NSImage(cgImage: ball, size: NSSize(width: 128, height: 128)) }
        try? FileManager.default.createDirectory(atPath: spritesDir, withIntermediateDirectories: true)
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        var speed = CGFloat(stored(defaults.object(forKey: "speed"), speedRange, defaultSpeed))
        spriteHeight = CGFloat(stored(defaults.object(forKey: "size"), sizeRange, defaultSize))

        animationRate = stored(defaults.object(forKey: "animation"), animationRange, 1)
        spriteOffset = CGFloat(stored(defaults.object(forKey: "offset"), offsetRange, 0))

        let candidates = [
            CommandLine.arguments.dropFirst().first,
            defaults.string(forKey: "sprite"),
            spriteFiles().first?.path,
            Bundle.main.path(forResource: "sprite", ofType: "gif"),
        ].compactMap { $0 }
        var sprite: Sprite?
        var launchWander = defaults.bool(forKey: "wander")
        walkFacing = Int(stored(defaults.object(forKey: "walkFacing"), 0...7, 2))
        migrateRemovedGames()
        migrateMetSpecies()
        migrateDirections()
        migrateBubbleStatic()
        syncShiny()   // buddies whose Shiny switch is on load their shiny art from the start
        for c in candidates {
            if let st = storedSettings(for: c) {   // this buddy's own values
                spriteHeight = CGFloat(st.size); spriteOffset = CGFloat(st.offset); animationRate = st.animation
                speed = CGFloat(st.speed); launchWander = st.wander
            }
            if let sp = withSpeed(loadSprite(path: walkArt(c), scale: scale), c, "walk", file: walkArt(c)) { sprite = sp; spritePath = c; break }
        }
        walker = Walker(sprite: sprite ?? fallbackSprite(scale: scale), speed: speed)
        installPack(spritePath)
        maxOverlap = stored(defaults.object(forKey: "maxOverlap"), 0...0.4, 0.10)   // before the migration refits with it
        topMargin = stored(defaults.object(forKey: "topMargin"), 0...12, 1.5)
        migrateSolver()   // looks written by an older solver are recomputed once
        ensureLooks(spritePath)   // a buddy that never got its looks (picked before they existed, or never opened) gets them now
        walker.notchPortal = notchPortal
        walker.notchShift = CGFloat(stored(defaults.object(forKey: "notchShift"), notchShiftRange, 0))
        walker.notchPad = CGFloat(stored(defaults.object(forKey: "notchPad"), notchPadRange, 0))
        walker.notchUseDefault = defaults.bool(forKey: "notchDefault")
        walker.flipped = isFlipped(spritePath)
        walker.wander = launchWander
        napEnabled = defaults.object(forKey: "nap") as? Bool ?? true
        walker.napDip = CGFloat(stored(defaults.object(forKey: "napDip"), napDipRange, 2))
        napStart = stored(defaults.object(forKey: "napStart"), napTimeRange, 0)
        napEnd = stored(defaults.object(forKey: "napEnd"), napTimeRange, 6)
        reactMeeting = defaults.object(forKey: "reactMeeting") as? Bool ?? true
        reactOffline = defaults.object(forKey: "reactOffline") as? Bool ?? true
        reactCalendar = defaults.object(forKey: "reactCalendar") as? Bool ?? false
        wardrobeOn = defaults.object(forKey: "wardrobeOn") as? Bool ?? false
        calendarLeadMinutes = stored(defaults.object(forKey: "calendarLead"), calendarLeadRange, 5)
        focusMinutes = stored(defaults.object(forKey: "focusLength"), focusRange, 25)
        breakMinutes = stored(defaults.object(forKey: "focusBreak"), breakRange, 5)
        focusNap = defaults.object(forKey: "focusNap") as? Bool ?? true
        offlineWatcher.onChange = { [weak self] off in self?.setOffline(off) }
        calendar.lead = calendarLeadMinutes * 60
        calendar.onHeadsUp = { [weak self] e in self?.upcoming = e; self?.walker.handle(.oneShot(Bubble.exclaimArt, tier: .urgent)) }
        presence.onChange = { [weak self] on in self?.setMeeting(on) }
        reactMusic = defaults.object(forKey: "reactMusic") as? Bool ?? true
        musicCover = defaults.object(forKey: "musicCover") as? Bool ?? false
        musicCoverPop = defaults.object(forKey: "musicCoverPop") as? Bool ?? true
        maxOverlap = stored(defaults.object(forKey: "maxOverlap"), 0...0.4, 0.10)
        topMargin = stored(defaults.object(forKey: "topMargin"), 0...12, 1.5)
        reactBattery = defaults.object(forKey: "reactBattery") as? Bool ?? true
        reactLock = defaults.object(forKey: "reactLock") as? Bool ?? true
        reactCurious = defaults.object(forKey: "reactCurious") as? Bool ?? true
        reactClaude = defaults.object(forKey: "reactClaude") as? Bool ?? true
        reactBuild = defaults.object(forKey: "reactBuild") as? Bool ?? true
        reactGit = defaults.object(forKey: "reactGit") as? Bool ?? true
        notchPortal = defaults.object(forKey: "notchPortal") as? Bool ?? true
        reactTrail = defaults.object(forKey: "reactTrail") as? Bool ?? true
        reactAudio = defaults.object(forKey: "reactAudio") as? Bool ?? true
        reactDrives = defaults.object(forKey: "reactDrives") as? Bool ?? true
        reactDisplays = defaults.object(forKey: "reactDisplays") as? Bool ?? true
        reactStrain = defaults.object(forKey: "reactStrain") as? Bool ?? true
        reactLowPower = defaults.object(forKey: "reactLowPower") as? Bool ?? true
        reactScreenshot = defaults.object(forKey: "reactScreenshot") as? Bool ?? false
        reactDownloads = defaults.object(forKey: "reactDownloads") as? Bool ?? false
        reactDisk = defaults.object(forKey: "reactDisk") as? Bool ?? true
        reactGreet = defaults.object(forKey: "reactGreet") as? Bool ?? true
        reactPet = defaults.object(forKey: "reactPet") as? Bool ?? true
        reactGifts = defaults.object(forKey: "reactGifts") as? Bool ?? true
        reactBt = defaults.object(forKey: "reactBt") as? Bool ?? true
        reactAirDrop = defaults.object(forKey: "reactAirDrop") as? Bool ?? false
        reactRecorders = defaults.object(forKey: "reactRecorders") as? Bool ?? true
        reactUSB = defaults.object(forKey: "reactUSB") as? Bool ?? true
        reactLong = defaults.object(forKey: "reactLong") as? Bool ?? true
        reactTrophies = defaults.object(forKey: "reactTrophies") as? Bool ?? true
        reactHaptics = defaults.object(forKey: "reactHaptics") as? Bool ?? true
        walker.groundShadow = defaults.object(forKey: "groundShadow") as? Bool ?? true
        smartIntegration = defaults.object(forKey: "smartIntegration") as? Bool ?? true
        autoSync = defaults.object(forKey: "autoSync") as? Bool ?? true
        walker.footprints = defaults.object(forKey: "footprints") as? Bool ?? true
        walker.notchBed = defaults.object(forKey: "notchBed") as? Bool ?? true
        walker.onClaudeDone = { [weak self] in
            self?.claudeSessions = self?.claudeSessions.filter { $0.value.state != .done } ?? [:]
            self?.recomputeClaude(replayDone: false)
        }
        walker.onNapChange = { [weak self] _ in self?.updateIcon(); self?.wild.changed() }
        walker.onPresenceChange = { [weak self] in self?.wild.changed() }
        walker.onSleepHoldEnd = { [weak self] in self?.updateNight() }
        walker.onBubble = { [weak self] tag, tier in self?.bubbleShown(tag: tag, tier: tier) }
        walker.onMoodChange = { [weak self] in self?.panel.refreshLive() }
        reactions.onMusic = { [weak self] on in
            self?.walker.handle(.music(on))
            self?.songForget?.cancel(); self?.songForget = nil
            if !on {   // the song it was playing is forgotten only after 5 s of silence, so a pause / play blip never pops again
                AlbumCover.cancel(); self?.songPending?.cancel()
                let w = DispatchWorkItem { [weak self] in self?.lastPopID = nil; self?.currentSongID = nil }
                self?.songForget = w
                DispatchQueue.main.asyncAfter(owner: "AppDelegate.applicationDidFinishLaunching", deadline: .now() + 5, execute: w)
            }
            self?.refresh()
        }
        reactions.onTrack = { [weak self] id in self?.trackChanged(id) }
        reactions.onPower = { [weak self] info, initial in self?.handlePower(info, initial: initial) }
        walker.ballProvider = { [weak self] in self?.ballPoint() }
        walker.ballKindProvider = { [weak self] in self?.currentBallKind() ?? .poke }
        walker.typesProvider = { [weak self] in
            guard let self, let p = self.spritePath else { return [] }
            return Pokedex.entry(forSpriteNamed: spriteDisplayName(p))?.types ?? []
        }
        reactions.onLock = { [weak self] on in
            guard let self else { return }
            self.locked = on; self.updateNight(); self.setMetricsRate(fast: self.menuOpen)
            if on { self.lockedAt = Date() }
            if !on {
                self.greetIfNewDay()
                if let at = self.lockedAt { self.bringGifts(away: Date().timeIntervalSince(at)) }
                self.lockedAt = nil
                if self.enabled, !self.meeting {   // unlocking throws the buddy out of the ball again, once the bar is back
                    self.walker.spawnPending = true
                    for t in [0.6, 1.8, 3.5] { DispatchQueue.main.asyncAfter(owner: "AppDelegate.applicationDidFinishLaunching", deadline: .now() + t) { [weak self] in self?.walker.trySpawn() } }
                    DispatchQueue.main.asyncAfter(owner: "AppDelegate.applicationDidFinishLaunching", deadline: .now() + 4) { [weak self] in self?.walker.spawnPending = false }
                }
            }
        }
        walker.bubbleDX = CGFloat(stored(defaults.object(forKey: "bubbleX"), bubbleXRange, 0))
        walker.bubbleDY = CGFloat(stored(defaults.object(forKey: "bubbleY"), bubbleOffsetRange, 0))
        walker.bubbleScale = CGFloat(stored(defaults.object(forKey: "bubbleScale"), bubbleScaleRange, 1.0))
        walker.bubbleFlip = defaults.bool(forKey: "bubbleFlip")
        walker.onWalked = { [weak self] pts in self?.addWalked(pts) }
        if let spritePath { markSeen(spritePath); homeSprite = spritePath }

        // Flush the walk stats on quit, including a plain `kill` (build.sh --install uses pkill).
        signal(SIGTERM, SIG_IGN)
        termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource?.setEventHandler { NSApp.terminate(nil) }
        termSource?.resume()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        startMetrics()
        updateIcon()
        statusItem.button?.toolTip = "WindowWalker"
        statusItem.button?.appearsDisabled = !enabled
        if let button = statusItem.button {   // drop GIFs on the pokeball to add them
            let drop = DropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onSprites = { [weak self] urls in self?.importGIFs(urls) }
            button.addSubview(drop)
        }
        if let button = statusItem.button {   // a click opens the settings panel; a right-click gives a tiny About / Quit menu
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        readStayAwake { [weak self] s in self?.recoverStayAwakeOrphan(s) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in self?.stayAwakeOnQuit() }
        if enabled { start(animated: true) }
        #if SELFTEST
        installSelfTest()
        #endif
    }

    func applicationWillTerminate(_ n: Notification) { walker.flushStats(); stayAwakeOnQuit() }

    /// Where the menu bar pokeball is (screen coordinates), or nil if it isn't laid out on the primary screen yet.
    #if SELFTEST
    var testFakeBall = false   // gives the status item a position so the real recall / release run in the test copy
    #endif
    func ballPoint() -> NSPoint? {
        #if SELFTEST
        if testFakeBall, let screen = NSScreen.screens.first { return NSPoint(x: screen.frame.maxX - 200, y: screen.frame.maxY - 12) }
        #endif
        guard let f = statusItem?.button?.window?.frame, f.width > 0, let screen = NSScreen.screens.first,
              f.midX > screen.frame.minX, f.midX < screen.frame.maxX, f.midY > screen.frame.maxY - 60 else { return nil }
        return NSPoint(x: f.midX, y: f.midY)
    }

    func start(animated: Bool = false) {
        walker.cancelTransition()   // switched on while the buddy was still going into the ball: that recall ends here (its completion would hide the window)
        if animated, ballPoint() != nil { walker.expectSpawn() }   // refresh() below lays the bar out and shows the window: the buddy must not flash there in its old pose before the ball
        if !observing {
            observing = true
            let ws = NSWorkspace.shared.notificationCenter
            for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.screensDidWakeNotification,
                      NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
                ws.addObserver(self, selector: #selector(environmentChanged), name: n, object: nil)
            }
            // A Space switch (a fullscreen app comes or goes) has its own handler: hide / show in the same run-loop turn, then a few one-shot re-checks.
            for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
                ws.addObserver(self, selector: #selector(spaceChanged), name: n, object: nil)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(spaceChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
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
        if reactMeeting { presence.start() }
        if reactOffline { offlineWatcher.start() }
        if reactCalendar { calendar.start { _ in } }
        lastDisplayID = mainDisplay?.id
        reconcileDisplayProfile()   // this buddy's look for the main display, if it has a profile
        syncScale()
        updateNight()
        scheduleNightTimer()
        refresh()
        updateIcon()
        if animated, let path = spritePath, rollLuckyShiny(path) { reloadSprite(); installPack(path) }   // an appearance: launch or switched on
        if animated, let p = ballPoint() {   // thrown out of the pokeball, then happy to be out
            announceLuckyShiny(after: 2.4)
            walker.spawn(from: p)
            walker.handle(.oneShot(Bubble.heartArt, delay: 0.55))
        }
    }

    /// Off means nothing is listening or running.
    func stop() {
        nightTimer?.cancel()
        nightTimer = nil
        reactions.stop()
        awareness.stop()
        configurePet()
        presence.stop()
        offlineWatcher.stop(); offline = false; offlineNotice?.cancel()
        calendar.stop(); upcoming = nil
        wardrobeWork?.cancel()
        cancelFocusTimer(); focusPhase = .idle; focusEnds = nil; walker.setFocus(false)
        if focusNapping { focusNapping = false; forcedNap = false }
        meeting = false
        walker.suppressed = false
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
    func updateNight() {
        if forcedNap && !walker.asleep { walker.setNight(true, force: true); return }   // an explicit nap outranks Claude and Focus
        walker.setNight(walker.claude != .none ? false : (forcedNap || isNightNow || (reactLock && locked)))   // Claude wakes it
    }

    enum SkyPhase { case day, dusk, night, dawn }
    /// The studio's sky follows the sleep window you set: night while it is bedtime, dawn in the hour after the wake time, dusk in the hour
    /// before bedtime, day otherwise (always day when Sleep at Night is off).
    func skyPhase() -> SkyPhase {
        guard napEnabled, napStart != napEnd else { return .day }
        if isNightNow { return .night }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let t = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        func until(_ h: Double) -> Double { var d = h - t; if d < 0 { d += 24 }; return d }
        if until(napStart) <= 1 { return .dusk }
        if 24 - until(napEnd) <= 1 { return .dawn }   // the hour after waking
        return .day
    }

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

    func refresh() { if enabled { walker.requestLayout() }; panel.refreshLive() }

    /// A Space switch: lay out at once (the buddy is gone before a fullscreen transition ends, and back the instant a normal desktop returns), then re-check
    /// at a few fixed delays because the transition can settle later. One-shot timers only; a newer notification voids the older ones (`spaceCheckToken`).
    @objc func spaceChanged() {
        guard enabled else { return }
        spaceCheckToken &+= 1
        let token = spaceCheckToken
        walker.confineToDesktops()   // a desktop may have been created or a fullscreen Space may have appeared
        walker.requestLayout()
        for d in [0.15, 0.4, 0.9, 1.6, 3.0] {
            DispatchQueue.main.asyncAfter(owner: "AppDelegate.spaceChanged", deadline: .now() + d) { [weak self] in
                guard let self, token == self.spaceCheckToken, self.enabled else { return }
                self.walker.requestLayout()
            }
        }
    }

    /// Fullscreen transitions animate, so re-check once they've settled.
    @objc func environmentChanged() {
        walker.flushStats()   // keeps the walk total current without a timer
        if let d = mainDisplay, d.id != lastDisplayID { lastDisplayID = d.id; reconcileDisplayProfile() }   // a different main display: this buddy's look there
        syncScale()
        #if SELFTEST
        sizeCheckLater("display")
        #endif
        if abs(LookSolver.barPt - lastBarPt) > 0.5 { lastBarPt = LookSolver.barPt; refitAutoSized() }   // another bar height: the sizes the app chose follow it
        updateNight()
        scheduleNightTimer()   // also covers clock / time zone changes
        if reactClaude { claudeWatcher.scan() }   // drops a crashed session's stale registry file
        refresh()
        for d in [0.4, 1.5] { DispatchQueue.main.asyncAfter(owner: "AppDelegate.environmentChanged", deadline: .now() + d) { [weak self] in self?.refresh() } }
    }

    // MARK: Menu

    @objc func statusClicked(_ sender: Any?) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            panel.close()
            let m = NSMenu()
            m.addItem(withTitle: "Help & Symbols…", action: #selector(showHelp), keyEquivalent: "").target = self
            m.addItem(withTitle: "About WindowWalker", action: #selector(showAbout), keyEquivalent: "").target = self
            m.addItem(.separator())
            m.addItem(withTitle: "Quit WindowWalker", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem.menu = m
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            panel.toggle()
        }
    }

    func panelWillOpen() {
        readStayAwake()
        markIssuesSeen()
        menuOpen = true
        setMetricsRate(fast: true)
        if settingsWindow?.isOpen == true { settingsWindow?.tuckAway() }   // opening the tray must not drag the settings window up with it
        walker.flushStats()
        if reactClaude { claudeWatcher.scan() }   // belt and braces: be sure the sprite shows Claude's real state
        scanStrainCause()
    }

    /// The buddy's "!" and hop for a ball click. Called by the panel AFTER the popover is up: building the panel stalls the main thread, and a bubble
    /// or hop made before that has used up most of its second by the first commit (the "!" never showed, the hop looked cut).
    func panelDidShow() { walker.handle(.panelOpened) }

    func panelDidClose() {
        menuOpen = false
        setMetricsRate(fast: false)
        panelFilter = nil
        Pokedex.reset()
        BuddyRowView.dropMemory()   // the previews go with the picker
    }

    @objc func showHelp() { HelpWindowController.shared.show() }

    @objc func showAbout() {
        walker.flushStats()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let credits = NSMutableAttributedString(string: statsText(total: spriteFiles().count, files: spriteFiles()) + "\n\n",
                                                attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
        credits.append(Credits.attributed())   // the sprite art is SpriteCollab's, not ours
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
        checkTrophies()
    }

    func markSeen(_ path: String) {
        var seen = defaults.stringArray(forKey: "seen") ?? []
        guard !seen.contains(path) else { return }
        seen.append(path)
        defaults.set(seen, forKey: "seen")
        if let id = speciesID(path) { dex.addMet(id) }
        if walker != nil { checkTrophies() }
    }

    func statsText(total: Int, files: [URL]) -> String {
        let mm = defaults.double(forKey: "walkedMM")
        let dist = mm < 10 ? String(format: "%.0f mm", mm) : mm < 1000 ? String(format: "%.0f cm", mm / 10)
                 : mm < 1_000_000 ? String(format: "%.1f m", mm / 1000) : String(format: "%.2f km", mm / 1_000_000)
        var s = "Walked \(dist)"
        if total > 0 {
            let seen = Set(defaults.stringArray(forKey: "seen") ?? [])
            s += " · Met \(files.filter { seen.contains($0.path) }.count) of \(total)"
        }
        s += " · \(trophyText) · \(treasureText)"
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

    func setNotchPortal(_ on: Bool) {
        notchPortal = on
        defaults.set(on, forKey: "notchPortal")
        walker.notchPortal = on
        walker.restartWalk()
        refresh()
    }

    /// The notch sliders: `live` moves the glowing guide lines while dragging, the commit saves and rebuilds the walk.
    func setNotchShift(_ v: Double, commit: Bool) {
        walker.notchShift = CGFloat(v.rounded())
        if commit { defaults.set(v.rounded(), forKey: "notchShift"); walker.restartWalk(); refresh() }
        walker.showNotchGuide()
    }

    func setNotchPad(_ v: Double, commit: Bool) {
        walker.notchPad = CGFloat(v.rounded())
        if commit { defaults.set(v.rounded(), forKey: "notchPad"); walker.restartWalk(); refresh() }
        walker.showNotchGuide()
    }

    /// "Default portal" switch: on = the portals sit on the real notch (the slider values are kept), off = they go back to the adjusted spot.
    func setNotchDefault(_ on: Bool) {
        walker.notchUseDefault = on
        defaults.set(on, forKey: "notchDefault")
        walker.restartWalk()
        refresh()
        walker.showNotchGuide()
    }

    func setEnabled(_ on: Bool) { if on != enabled { toggleEnabled() } }
    func setFlip(_ on: Bool) { if on != walker.flipped { toggleFlip(); reloadSprite(); installPack(spritePath) } }   // standing animations are baked against the flip, so reload them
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
        saveSpriteSettings()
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
            DispatchQueue.main.asyncAfter(owner: "AppDelegate.toggleEnabled", deadline: .now() + 0.6) { [weak self] in self?.updateIcon() }   // the ball closes once the sprite is home
        }
    }

    func setSize(_ v: Double) {
        if let p = spritePath, abs(CGFloat(v) - spriteHeight) > 0.05 { markUserSized(p) }   // the user chose a size: never fitted again
        spriteHeight = CGFloat(v)
        defaults.set(v, forKey: "size")
        saveSpriteSettings()
        reloadSprite()
        refresh()
        autoSyncFollowWalk()   // animations the app sized itself follow the walk's new size
    }

    func setAnimation(_ v: Double) {
        animationRate = (v * 20).rounded() / 20
        defaults.set(animationRate, forKey: "animation")
        saveSpriteSettings()
        walker.restartFrames()
    }

    func setOffset(_ v: Double) {
        let o = (v * 10).rounded() / 10   // one decimal, like the auto fit: rounding to a whole point moved a fitted walk 0.3 pt and made a plain Save of an Auto buddy Custom
        if let p = spritePath, abs(CGFloat(o) - spriteOffset) > 0.05 { markUserSized(p) }
        spriteOffset = CGFloat(o)
        defaults.set(o, forKey: "offset")
        saveSpriteSettings()
        walker.metricsChanged()   // the pause pictures were placed relative to the walk's old stand height
        refresh()   // moves the window only; the walk keeps running
        autoSyncFollowWalk()
    }

    func setSpeed(_ v: Double) {
        defaults.set(v, forKey: "speed")
        walker.setSpeed(CGFloat(v))
        saveSpriteSettings()
        refresh()
    }

    /// `manual`: picked by a person (menu, drop, URL), so it becomes the usual buddy and is remembered. The Wardrobe's swaps are not.
    func useSprite(_ path: String, manual: Bool = true) {
        // Every buddy has its own values: the one leaving is remembered (even if it never had an entry), the one arriving gets its
        // own, or the defaults if it has never been adjusted.
        rollLuckyShiny(path)   // once per appearance; before the picture loads so it comes out shiny
        walkFacing = storedWalkFacing(path) ?? defaultRow(path); defaults.set(walkFacing, forKey: "walkFacing")   // its saved direction, else forward (right 3/4 view, else right)
        let own = storedSettings(for: path) ?? SpriteSettings(speed: defaultSpeed, size: defaultSize, offset: 0, animation: 1, flip: isFlipped(path), wander: false)
        guard let sp = withSpeed(loadSprite(path: walkArt(path), scale: scale, height: CGFloat(own.size)), path, "walk", file: walkArt(path)) else { return }
        if path != spritePath { saveSpriteSettings() }
        let previousPath = spritePath
        spritePath = path
        markSeen(path)
        if manual { homeSprite = path; defaults.set(path, forKey: "sprite") }
        updatePickMarks()
        let apply = { [weak self] in
            guard let self else { return }
            self.applySettings(own)
            self.installPack(path)
            self.walker.setSprite(sp)
            self.reconcileDisplayProfile()   // its look for the display it is on (it changes the size, so it belongs to the picture)
            self.refresh()
            // Everything below is heavy (the panel is rebuilt, looks are solved) and changes nothing the screen shows of the buddy. During a swap this
            // block runs between the recall and the throw-out, while the bar is empty: a stall there froze the hand-over and the new buddy appeared late
            // or half-formed. It now waits one main-queue turn, i.e. until the release has been committed and the ball is already rolling.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.ensureLooks(path)      // links, walk fit and every animation's look, stored at once for a buddy that has none
                self.panel.reload()   // the hero, Speed, Size and Movement now belong to the new buddy
                if previousPath != path, self.settingsWindow?.isOpen == true { self.settingsWindow?.buddyChanged(from: previousPath, to: path) }
                self.announceLuckyShiny(after: self.enabled ? 2.4 : 0.4)
            }
        }
        if enabled, let ball = ballPoint() { walker.swap(ball: ball, apply: apply) } else { apply() }   // "Go, X!"
    }

    /// Moves the pokeball marker in the open panel to the sprite that was just picked.
    func updatePickMarks() {
        panel.view?.pickMarksChanged(to: spritePath)
    }

    // MARK: Claude Code

    /// `tool`: what the hook says Claude is using (PreToolUse / PostToolUse). The registry (`tracked`) knows no tools, so its
    /// "working" keeps the tool a hook last reported for that session.
    func handleClaude(_ action: String, session: String, tracked: Bool = false, tool: ClaudeTool? = nil, contextTokens: Int? = nil, diff: (Int, Int)? = nil) {
        guard reactClaude, enabled else { return }
        if let diff, action == "done" { showDiff(diff, session: session) }
        if let tokens = contextTokens { checkContext(tokens, session: session) }
        let wasTracked = claudeSessions[session]?.tracked ?? false
        switch action {
        case "working":
            let kept = tracked && claudeSessions[session]?.state == .working ? claudeSessions[session]?.tool : nil
            claudeSessions[session] = ClaudeSession(state: .working, at: Date(), tracked: tracked || wasTracked, tool: tracked ? kept : tool)
        case "waiting": claudeSessions[session] = ClaudeSession(state: .waiting, at: Date(), tracked: tracked || wasTracked)
        case "done":
            if let s = claudeSessions[session], s.state == .done, Date().timeIntervalSince(s.at) < 3 { return }   // the registry and a hook both say so
            claudeSessions[session] = ClaudeSession(state: .done, at: Date())
        case "start", "end": claudeSessions[session] = nil; contextLevels[session] = nil; diffTotals[session] = nil
        case "reset": claudeSessions = [:]
        default: return
        }
        recomputeClaude(replayDone: action == "done")
    }

    /// How big the change was: after Claude finishes, a bubble with the lines it added ("+45", "1K+") or, when it only deleted, removed ("-12").
    /// The hook sends the repo's total vs HEAD; a session's second Stop shows the difference to its first, so it is this turn's work.
    func showDiff(_ now: (Int, Int), session: String) {
        let old = diffTotals[session]
        diffTotals[session] = now
        var add = now.0, del = now.1
        if let old, now.0 >= old.0, now.1 >= old.1 { add = now.0 - old.0; del = now.1 - old.1 }
        guard add + del > 0 else { return }
        let n = add > 0 ? add : del
        let label = n >= 1000 ? "\(min(n / 1000, 9))K+" : (add > 0 ? "+\(n)" : "-\(n)")
        walker.handle(.oneShot(Bubble.text(label), delay: 1.2, duration: 2.5, sync: .afterEnd))
    }

    /// The context window filling up. The hook reads the tokens of the last reply from the transcript and sends `&ctx=<tokens>`.
    /// A one-shot bubble at 80% and a louder one at 92%, once per level per session; a drop below 70% (/compact, /clear) re-arms it.
    /// The window is 200k tokens unless the session has already gone past that (then 1M); `contextWindow` overrides it.
    func checkContext(_ tokens: Int, session: String) {
        let override = Int(stored(UserDefaults.standard.object(forKey: "contextWindow"), 50_000...2_000_000, 200_000))
        let window = tokens > override ? max(override, 1_000_000) : override
        let used = Double(tokens) / Double(window)
        let old = contextLevels[session] ?? 0
        let level = used >= 0.92 ? 2 : used >= 0.8 ? 1 : (used < 0.7 ? 0 : old)
        contextLevels[session] = level
        guard level > old else { return }
        walker.handle(.oneShot(Bubble.awareness(level == 2 ? .contextFull : .contextLow), duration: 3, tier: level == 2 ? .urgent : .normal))
        if level == 2 { haptic(.waiting) }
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
        let tool = claudeSessions.values.filter { $0.state == .working }.max { $0.at < $1.at }?.tool   // the busiest session's latest tool
        if mood != walker.claude || (mood == .done && replayDone) {
            walker.setClaude(mood, tool: tool)
            if mood == .waiting { haptic(.waiting) } else if mood == .done { haptic(.done) }
            if mood != .none { forcedNap = false }   // a Claude event ends an explicit nap
            updateNight()   // Claude wakes a sleeping sprite; when it is over, bedtime applies again
            refresh()
            updateIcon()
        } else if mood == .working, tool != walker.claudeTool {
            walker.setClaudeTool(tool)   // same mood, another tool: the icon changes in place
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

    /// Camera or microphone started / stopped: hide the sprite for the meeting (it hops back into its pokéball) and bring it
    /// back afterwards. Hidden beats everything else, because nothing else can be seen.
    func setMeeting(_ on: Bool) {
        guard on != meeting, reactMeeting || !on else { return }
        meeting = on
        if on {
            walker.suppressed = true
            if enabled, let p = ballPoint() { walker.recall(to: p) } else { walker.hide() }
        } else {
            walker.suppressed = false
            refresh()
            if enabled, let p = ballPoint() { walker.release(from: p) }
        }
        updateIcon()
    }

    /// The connection dropped or came back. A short blip stays quiet; a real outage gets a worried "…", and coming back a heart.
    func setOffline(_ off: Bool) {
        guard reactOffline || !off else { return }
        offline = off
        offlineNotice?.cancel()
        if off {
            offlineSince = Date()
            let w = DispatchWorkItem { [weak self] in self?.walker.handle(.oneShot(Bubble.dotsArt)) }
            offlineNotice = w
            DispatchQueue.main.asyncAfter(owner: "AppDelegate.setOffline", deadline: .now() + offlineDelay, execute: w)
        } else {
            if let s = offlineSince, Date().timeIntervalSince(s) >= offlineDelay { walker.handle(.oneShot(Bubble.heartArt)) }
            offlineSince = nil
        }
    }

    func setReactOffline(_ on: Bool) {
        reactOffline = on
        defaults.set(on, forKey: "reactOffline")
        if on { if enabled { offlineWatcher.start() } } else { offlineWatcher.stop(); offline = false; offlineNotice?.cancel() }
    }

    /// Turning the heads-up on asks for calendar access (once). If it is refused the switch goes back off and System Settings opens.
    func setReactCalendar(_ on: Bool, row: SwitchRowView?) {
        reactCalendar = on
        defaults.set(on, forKey: "reactCalendar")
        guard on else { calendar.stop(); upcoming = nil; return }
        calendar.lead = calendarLeadMinutes * 60
        calendar.start { [weak self, weak row] granted in
            guard let self, !granted else { return }
            self.reactCalendar = false
            self.defaults.set(false, forKey: "reactCalendar")
            row?.setOn(false)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
        }
    }

    func setCalendarLead(_ minutes: Double) {
        calendarLeadMinutes = minutes
        defaults.set(minutes, forKey: "calendarLead")
        calendar.lead = minutes * 60
    }

    func setReactMeeting(_ on: Bool) {
        reactMeeting = on
        defaults.set(on, forKey: "reactMeeting")
        if on { if enabled { presence.start() } } else { presence.stop(); setMeeting(false) }
    }

    /// One-time: the menu bar mini-games are gone; drop their stored best scores.
    func migrateRemovedGames() {
        guard !defaults.bool(forKey: "gamesRemoved") else { return }
        for k in ["gameBest", "flappyBest"] { defaults.removeObject(forKey: k) }
        defaults.set(true, forKey: "gamesRemoved")
    }

    /// Puts every setting back to how a fresh install starts (sprites, stats and the sprite you picked are kept).
    @objc func resetSettings() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Reset all settings?"
        alert.informativeText = "Speed, size, bedtime, reactions and bubble positions go back to how they started. Your buddies, stats and the sprite you picked are kept."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reset").hasDestructiveAction = true   // HIG: a destructive default is marked as such
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        resetSettingsNow()
    }

    func resetSettingsNow() {
        let sinceBeforeReset = stayAwakeSince
        for k in ["eventAnims", "speed", "size", "offset", "animation", "wander", "nap", "napStart", "napEnd", "napDip", "bubbleX", "bubbleY", "bubbleScale", "bubbleFlip", "variantLooks", "bubbleCustom", "spriteCanvasWidth", "spriteCanvasSig", "resyncBackup", "resyncRun", "maxOverlap", "topMargin", "autoSized", "userSized", "walkFacing", "walkFaces",
                  "reactMusic", "musicCover", "musicCoverPop", "reactBattery", "reactLock", "reactCurious", "reactClaude", "reactMeeting", "reactBuild", "reactGit", "notchPortal", "notchShift", "notchPad", "notchDefault", "reactTrail", "reactAudio", "reactDrives", "reactDisplays", "reactStrain", "reactLowPower", "reactScreenshot", "reactDownloads", "reactDisk", "reactGreet", "reactPet", "friendship", "reactGifts", "treasures", "reactBt", "reactAirDrop", "reactRecorders", "reactUSB", "reactLong", "reactTrophies", "reactHaptics", "groundShadow", "footprints", "smartIntegration", "autoSync", "autoLooks", "smartLinks", "notchBed", "greetDay", "greetStreak", "reactOffline", "reactCalendar",
                  "stayAwakeLowBattery", "wildEvery", "wildStay", "wildOnlyNew", "wildHabitat", "wildLegendary", "wildDodge", "wildLegendOdds", "stayAwakeSince", "stayAwakeCap", "chirps", "chirpVolume", "chirpQuiet", "chirpTick", "shiny", "wardrobeOn", "wardrobe", "calendarLead", "focusLength", "focusBreak", "focusNap", "collapsed", "menuVersion", "flips", "spriteSettings", "reactionPriority"] {
            defaults.removeObject(forKey: k)
        }
        spriteHeight = CGFloat(defaultSize)
        animationRate = 1
        spriteOffset = 0
        napEnabled = true; napStart = 0; napEnd = 6
        topMargin = 1.5; maxOverlap = 0.10; walkFacing = defaultRow(spritePath); walker.napDip = 2; walker.bubbleDX = 0; walker.bubbleDY = 0; walker.bubbleFlip = false
        walker.wander = false; walker.flipped = isFlipped(spritePath)
        musicCover = false; lastPopID = nil; currentSongID = nil; songPending?.cancel(); AlbumCover.cancel(); walker.setCover(nil)
        musicCoverPop = true
        reactMusic = true; reactBattery = true; reactLock = true; reactCurious = true; reactClaude = true; reactMeeting = true; reactBuild = true; reactGit = true; reactTrail = true; tasks = [:]; finishingLanes = [:]; notchPortal = true; walker.notchPortal = true; walker.notchShift = 0; walker.notchPad = 0; walker.notchUseDefault = false; builds = [:]; applyBuild(); reactAudio = true; reactDrives = true; reactDisplays = true; reactStrain = true; reactLowPower = true; reactScreenshot = false; reactDownloads = false; reactDisk = true; reactGreet = true; reactPet = true; reactGifts = true; reactBt = true; reactAirDrop = false; reactRecorders = true; reactUSB = true; reactLong = true; reactTrophies = true; reactHaptics = true; walker.groundShadow = true; walker.footprints = true; walker.notchBed = true; configureAwareness(); reactOffline = true
        reactCalendar = false; calendar.stop(); upcoming = nil
        wardrobeOn = false; wardrobeWork?.cancel(); calendarLeadMinutes = 5; calendar.lead = 300
        endFocus(); focusMinutes = 25; breakMinutes = 5; focusNap = true
        if let home = homeSprite, home != spritePath { useSprite(home, manual: false) }
        stayAwakeAfterReset(since: sinceBeforeReset)
        walker.setSpeed(CGFloat(defaultSpeed))
        walker.restartFrames()
        shinyNow = []; syncShiny()
        reloadSprite()
        if enabled { configureReactions(); claudeWatcher.start(); presence.start() }
        updateNight(); scheduleNightTimer(); refresh(); updateIcon()
    }

    func setReactClaude(_ on: Bool) {
        reactClaude = on
        defaults.set(on, forKey: "reactClaude")
        if on { claudeWatcher.start() } else { claudeWatcher.stop(); claudeSessions = [:]; recomputeClaude(replayDone: false) }
    }

    // MARK: Reactions

    func configureReactions() {
        reactions.configure(music: reactMusic, battery: reactBattery, lock: reactLock)
        configureAwareness()
        configurePet()
    }

    /// Battery and charger: a heart when plugged in, a "?" when unplugged, slow and sleepy at 20% or less, quicker while charging.
    func handlePower(_ info: PowerInfo, initial: Bool) {
        let previous = powerInfo
        powerInfo = info
        stayAwakeBattery(info)
        let factor: CGFloat = (info.plugged && info.charging) ? 1.4 : (!info.plugged && info.percent <= 20) ? 0.5 : 1
        if !initial, let previous {
            if info.plugged && info.percent >= 100 && previous.percent < 100 { walker.verdict(Bubble.awareness(.batteryFull), ok: true, seconds: 3) }   // full: cheer
            else if !previous.plugged && info.plugged { walker.handle(.oneShot(Bubble.boltArt)) }                                  // charger in: a lightning bolt
            else if previous.plugged && !info.plugged && info.percent <= 20 { walker.handle(.oneShot(Bubble.frownArt)); walker.handle(.mood(.sad)); raiseIssue("Battery is low", "\(info.percent)% left and unplugged", symbol: "battery.25percent") }     // unplugged while low: a frown, and a hurt look
            else if factor == 0.5 && walker.speedFactor != 0.5 { walker.handle(.oneShot(Bubble.frownArt)); walker.handle(.mood(.sad)) }                  // just dropped to 20%
        }
        if factor != walker.speedFactor { walker.speedFactor = factor; walker.restartWalk(); refresh() }
    }

    /// An app that has hardly been used before: a "?" (at most one every three minutes).
    @objc func appActivated(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return }
        lastApp = (id, app.localizedName ?? id)
        wardrobeActivate(id)
        guard reactCurious, enabled else { return }
        var uses = defaults.dictionary(forKey: "appUses") as? [String: Int] ?? [:]
        let seen = uses[id, default: 0]
        uses[id] = seen + 1
        defaults.set(uses, forKey: "appUses")
        if seen < 3, Date().timeIntervalSince(lastCurious) > 180 {
            lastCurious = Date()
            walker.handle(.oneShot(Bubble.questionArt))
        }
    }

    /// The menu bar ball: open while the sprite is out, closed when it is home or the app is off, with a "z" while it sleeps.
    /// What only you can ask for right now (the header shows it as a button beside the portrait for as long as it applies).
    /// The faint glow colour of a sleeping buddy's portrait: its first type's colour (a warm yellow when unknown).
    func sleepGlow() -> NSColor {
        guard let p = spritePath, let t = Pokedex.entry(forSpriteNamed: spriteDisplayName(p))?.types.first else { return NSColor(srgbRed: 1, green: 0.8, blue: 0.3, alpha: 1) }
        return Pokedex.color(forType: t)
    }
    func heroAction() -> (symbol: String, label: String, tint: NSColor, pill: Bool, run: () -> Void)? {
        if !enabled { return ("power", "Send out", Theme.ink, false, { [weak self] in self?.setEnabled(true); self?.panel.refreshLive() }) }
        if focusPhase != .idle { return ("stop.fill", "End Focus", ToggleControl.ballRed, false, { [weak self] in self?.stopFocus(); self?.panel.refreshLive() }) }
        return nil
    }

    /// What the buddy is feeling, as a portrait name: its face in the panel follows what is happening (Claude, builds, heat, sleep, music).
    func currentEmotion() -> String? {
        if !enabled { return nil }
        if walker.asleep { return "sigh" }
        switch walker.claude {
        case .waiting: return "worried"
        case .working: return "determined"
        case .done: return "joyous"
        case .none: break
        }
        switch walker.packState {
        case .pain: return "pain"
        case .sad: return "sad"
        case .cheer: return "happy"
        default: break
        }
        if walker.ambientLook == .hot { return "dizzy" }
        if walker.ambientLook == .strained { return "stunned" }
        if walker.buildTool != nil || walker.focusOn { return "determined" }
        if walker.musicOn { return "happy" }
        if offline { return "worried" }
        return nil
    }

    /// The portrait for that feeling, else the plain one (a buddy without emotion portraits always shows its normal face).
    func currentFace() -> CGImage? {
        guard let path = spritePath else { return nil }
        let url = URL(fileURLWithPath: path)
        if let e = currentEmotion(), let img = emotionPortrait(for: url, e) { return img }
        return previewImage(for: url)
    }

    /// One sample a second, ONLY while the tray is open (no timer exists while it is closed, so an idle app makes no wake-ups for it).
    func startMetrics() {
        setMetricsRate(fast: menuOpen)
        // Event-driven pauses (registered once, never removed): the display sleeping and the screen saver; the lock and Low Power Mode come from their own handlers.
        let ws = NSWorkspace.shared.notificationCenter
        for (n, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.screensAsleep = asleep; self?.setMetricsRate(fast: self?.menuOpen ?? false) }
        }
        for (n, on) in [("com.apple.screensaver.didstart", true), ("com.apple.screensaver.didstop", false)] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(n), object: nil, queue: .main) { [weak self] _ in
                self?.screensaverOn = on; self?.setMetricsRate(fast: self?.menuOpen ?? false)
            }
        }
    }

    /// One second apart while the tray is open; nothing at all while it is closed.
    func setMetricsRate(fast: Bool) {
        if !fast || locked || screensAsleep || screensaverOn {   // tray closed, locked, display asleep or screen saver: no one sees the charts; the sampler rests (no timer at all) until the tray opens
            metricsTimer?.invalidate(); metricsTimer = nil; metricsEvery = 0
            sampler.prime()
            return
        }
        let every = 1   // only ever runs while the tray is open: live charts
        if metricsTimer != nil, metricsEvery == every { return }
        metricsTimer?.invalidate()
        metricsEvery = every
        sampler.sample(seconds: metricsTimer == nil ? 1 : every)
        let t = Timer(timeInterval: TimeInterval(every), repeats: true) { [weak self] _ in self?.sampler.sample(seconds: every); self?.metricsTick?() }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        metricsTimer = t
    }

    func updateIcon() {
        let state: BallState = !enabled || meeting ? .home : (walker.asleep ? .asleep : .out)
        iconState = state
        statusItem?.button?.image = pokeballIcon(state: state, alert: issuesUnseen, bolt: stayAwakeOn)
        panel.refreshLive()
        settingsWindow?.refreshPreview()
    }

    /// Spotify reported a (new) track while playing: fetch its cover for the bubble, if the user asked for covers.
    /// The ONE funnel for "the song changed". Players post several notifications around a skip, so: the same song never fires twice (`lastPopID`, which a pause
    /// does not clear), notifications within 250 ms collapse into the last one, and the hop / pop happens at most every 1.5 s. The hop is immediate (`songHop`,
    /// no art swap, no walk rebuild); the cover, if there is one, pops in place on the music bubble when it arrives.
    func trackChanged(_ id: String) {
        guard musicCover || musicCoverPop, reactMusic, id != lastPopID else { return }
        songPending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.songChanged(id) }
        songPending = w
        DispatchQueue.main.asyncAfter(owner: "AppDelegate.trackChanged", deadline: .now() + 0.25, execute: w)   // one-shot; a newer notification cancels it
    }

    private func songChanged(_ id: String) {
        guard id != lastPopID, reactMusic else { return }
        lastPopID = id
        currentSongID = id
        let now = CACurrentMediaTime()
        let pop = musicCoverPop && now - lastPopAt >= 1.5
        #if SELFTEST
        WWLog.write("song", "id=\(id.suffix(4)) pop=\(pop) coverPop=\(musicCoverPop) gap=\(String(format: "%.2f", now - lastPopAt))")
        #endif
        var songCue: CueID = 0
        if pop { lastPopAt = now; songCue = walker.handle(.songHop) }
        guard id.hasPrefix("spotify:"), musicCover || pop else {
            if pop, !id.hasPrefix("spotify:") { walker.handle(.songCover(Bubble.noteDoubleArt), cue: songCue) }   // Music.app: no cover, the bubble pops its notes
            return
        }
        AlbumCover.fetch(trackID: id) { [weak self] art in
            guard let self, self.currentSongID == id else { return }   // the song moved on meanwhile
            if self.musicCover { self.walker.setCover(art) }   // nil (no cover available) keeps the notes
            if pop { self.walker.handle(.songCover(art ?? Bubble.noteDoubleArt), cue: songCue) }
        }
    }

    func setMusicCover(_ on: Bool) {
        musicCover = on; defaults.set(on, forKey: "musicCover")
        if !on { AlbumCover.cancel(); walker.setCover(nil) }
    }

    func setMusicCoverPop(_ on: Bool) { musicCoverPop = on; defaults.set(on, forKey: "musicCoverPop"); if !on && !musicCover { AlbumCover.cancel() } }
    func setReactMusic(_ on: Bool) { reactMusic = on; defaults.set(on, forKey: "reactMusic"); configureReactions() }
    func setReactBattery(_ on: Bool) {
        reactBattery = on; defaults.set(on, forKey: "reactBattery")
        if !on { powerInfo = nil; if walker.speedFactor != 1 { walker.speedFactor = 1; walker.restartWalk(); refresh() } }
        configureReactions()
    }
    func setReactLock(_ on: Bool) { reactLock = on; defaults.set(on, forKey: "reactLock"); if !on { locked = false }; updateNight(); configureReactions() }
    func setReactCurious(_ on: Bool) { reactCurious = on; defaults.set(on, forKey: "reactCurious") }

    @objc func toggleFlip() {
        guard spritePath != nil else { return }
        let on = !walker.flipped
        walker.setFlipped(on)
        saveSpriteSettings()
        refresh()
        settingsWindow?.refreshPreview()   // the stage mirrors the buddy the way the bar does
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
            if SpriteSheet.looksLikeSheet(url) {   // a wide still picture is probably a sheet of frames: ask how it is laid out
                switch importSheet(url, offerAsIs: true) { case .imported, .cancelled: continue; case .asIs: break }
            }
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
            case "claude":   // windowwalker://claude/<working|waiting|done|start|end|reset>?session=<id>[&tool=<Edit|Read|Grep|Bash|WebFetch|...>]
                let sid = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "session" }?.value ?? "default"
                let toolName = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "tool" }?.value
                let ctx = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ctx" }?.value.flatMap { Int($0) }
                let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "diff" }?.value?.split(separator: ",").compactMap { Int($0) }
                handleClaude(args.first?.lowercased() ?? "", session: sid, tool: toolName.flatMap { ClaudeTool($0) }, contextTokens: ctx,
                             diff: parts?.count == 2 ? (parts![0], parts![1]) : nil)
            case "build":   // windowwalker://build/<start|pass|fail|end|reset>?tool=<xcode|swift|npm|cargo|make|other>&id=<shell pid>
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                handleBuild(args.first?.lowercased() ?? "", tool: BuildTool(name: q.first { $0.name == "tool" }?.value ?? "other"),
                            id: q.first { $0.name == "id" }?.value ?? "default")
            case "long":   // windowwalker://long/<ok|fail>?secs=<seconds the command ran>
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                handleLong(args.first?.lowercased() == "ok", seconds: q.first { $0.name == "secs" }.flatMap { $0.value.flatMap(Double.init) } ?? 0)
            case "git":   // windowwalker://git/<ok|fail|conflict>?kind=<push|pull|fetch|clone|merge|rebase|cherry-pick|revert|commit|ci>&force=<0|1>
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                handleGit(args.first?.lowercased() ?? "", kind: q.first { $0.name == "kind" }?.value?.lowercased() ?? "", force: q.first { $0.name == "force" }?.value == "1")
            case "task":   // windowwalker://task/<start|progress|done|fail|end|reset>?id=<id>&label=<text>&color=<name>&progress=<0-1>&icon=<bubble>
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                func value(_ k: String) -> String? { q.first { $0.name == k }?.value }
                handleTask(args.first?.lowercased() ?? "", id: value("id") ?? "default", label: value("label"), color: value("color"), progress: value("progress").flatMap(Double.init), icon: value("icon"))
            case "resync":   // windowwalker://resync/<current|all?scope=auto|everything|undo>
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                switch args.first?.lowercased() {
                case "current": if let p = spritePath { runResync([p], .autoOnly) }
                case "all": startResyncAll(q.first { $0.name == "scope" }?.value?.lowercased() == "everything" ? .everything : .autoOnly)   // `everything` asks first
                case "undo": undoResync()
                default: break
                }
            case "encounter":   // windowwalker://encounter/now[?id=<number>] calls a wild one at once; encounter/run sends it away
                switch args.first?.lowercased() {
                case "now": wild.spawn(id: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value.flatMap(Int.init))
                case "run": wild.dismiss(fled: true)
                default: break
                }
            case "say":   // windowwalker://say?icon=<name> or ?text=<up to 3 chars>  [&tier=quiet|normal|urgent] [&seconds=0.5-10]
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                func value(_ k: String) -> String? { q.first { $0.name == k }?.value }
                handleSay(icon: value("icon"), text: value("text"), tier: value("tier"), seconds: value("seconds").flatMap(Double.init))
            case "react": handleSay(icon: args.first, text: nil, tier: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "tier" }?.value, seconds: nil)   // windowwalker://react/<icon>
            case "debug": if let a = args.first?.lowercased(), a == "on" || a == "off" { DebugHud.setOn(a == "on", walker: walker) }   // the debug view (DebugHud.swift)
            case "sleep": if let a = args.first?.lowercased(), a == "on" || a == "off", napEnabled != (a == "on") { toggleNap() }
            default: break
            }
        }
    }

    /// The "say something" API (URL scheme and Shortcuts): shows a one-shot bubble with a built-in icon (`Bubble.named`) or up to three
    /// characters in a tiny pixel font. Bubbles are 16x16 pixels, so this cannot show sentences. Returns whether anything was drawn.
    @discardableResult
    func handleSay(icon: String?, text: String?, tier: String?, seconds: Double?) -> Bool {
        guard enabled, Date().timeIntervalSince(lastSay) > 0.25 else { return false }   // a runaway script cannot machine-gun the sprite
        guard let art = text.flatMap({ Bubble.text($0) }) ?? icon.flatMap({ Bubble.named($0) }) else { return false }
        lastSay = Date()
        let t: BubbleTier = tier == "urgent" ? .urgent : tier == "quiet" ? .quiet : .normal
        walker.handle(.oneShot(art, duration: min(max(seconds ?? 2, 0.5), 10), tier: t))
        return true
    }

    /// Finds a sprite by name (case- and accent-insensitive), either "Name" or "Franchise/Name".
    func spriteMatching(_ query: String) -> URL? {
        func key(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let q = key(query)
        let root = URL(fileURLWithPath: spritesDir).path + "/"
        return spriteFiles().first { f in
            let rel = String(f.deletingPathExtension().path.dropFirst(root.count))
            return key(rel) == q || key(spriteDisplayName(f.path)) == q || key(f.deletingPathExtension().lastPathComponent) == q
        }
    }

    @objc func openFolder() { NSWorkspace.shared.open(URL(fileURLWithPath: spritesDir)) }
}

/// The menu bar ball as a drop target: dropped pictures that could be a buddy (GIF, APNG, WebP, PNG) are added to the library.
final class DropView: NSView {
    var onSprites: (([URL]) -> Void)?

    override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { fatalError() }

    private func sprites(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter(isSpriteFile)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { sprites(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pics = sprites(sender)
        guard !pics.isEmpty else { return false }
        onSprites?(pics)
        return true
    }
    override func mouseDown(with event: NSEvent) { superview?.mouseDown(with: event) }
}

extension AppDelegate {
    /// Settings > Reset buddy. Looks, settings, stats and Stay awake stay as they are.
    func resetBuddy() {
        if !focusNapping { forcedNap = false }   // an asked-for nap ends (a Focus break's nap stays); a real night still puts the buddy back to bed (updateNight below)
        walker.resetBuddy()
        guard enabled else { updateIcon(); return }
        updateNight()
        refresh()
        updateIcon()
    }
}
