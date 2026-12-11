import AppKit

/// The preview stage, in the look of the old handheld battle screen: a striped sunset sky, a grass platform with the buddy on it, a name
/// compass and a dialogue box ("A wild RAYQUAZA appeared!"). It is its own little world, apart from the buddy on the
/// bar: it can browse any Pokémon, every chip plays that animation straight from its own file (Hop is the pack's hop, Sleep its sleep),
/// the turn buttons pick an angle and the speed chips a speed for each animation. Nothing reaches the menu bar until **Save to menu bar**:
/// then the Pokémon shown, the walking angle and the animation speeds go to the real buddy.
final class StageView: NSView {
    unowned let app: AppDelegate
    var path: String?                 // the Pokémon being previewed (its walk file)
    var facing = 7                    // 7 = the 3/4 view looking at you (down-left), 0 front, ... (SpriteCollab's rows)
    var facingChanged = false
    var speeds: [String: Double] = [:]   // draft speed per animation key (a mood's name, or "x:<Extra>")
    var key = "walk"                  // the animation showing
    let arena = CALayer()
    let spriteLayer: CALayer = { let l = CALayer(); l.actions = Walker.noImplicit; return l }()   // picture / transform swaps never cross-fade or ease
    let flash = CALayer()
    let compass = PixelCompass()   // top left: which way the buddy's art faces
    let dialogue = DialogueView()
    // Two tabs under the stage: the character (animation, angle, speed, reactions) and the speech bubble (kind and where it sits).
    var tab = 0
    let tabChips: [PixelTab]
    let strip = FilmStripView(frame: .zero)   // the film strip of this Pokémon's own animations
    let bubbleReset = PixelButton(title: "RESET POSITION")
    let speedSteps = PixelSteps(label: "SPEED", values: [0.25, 0.5, 1, 2], names: ["¼×", "½×", "1×", "2×"])   // top right of the stage
    let bubbleLayer = CALayer()      // the speech bubble preview, dragged to where it should sit on the bar
    var bubbleDX: CGFloat = 0, bubbleDY: CGFloat = 0
    var bubbleChanged = false
    var bubbleFlip = false
    var symbol = "exclaim"          // the symbol the preview bubble shows (preview only; the bar picks its own by what happens)
    let symStrip = FilmStripView(frame: .zero)
    let symPrev = PixelArrow(pointsRight: false), symNext = PixelArrow(pointsRight: true)
    let flipChip = PixelButton(title: "FLIP")
    #if SELFTEST
    var testView: NSView?
    #endif
    var barEdge: CALayer?
    var barGlass: CALayer?   // the dark glass of the menu bar canvas: it fades out at both sides instead of ending in a border
    var bubbleScale: CGFloat = 1
    let scaleSlider = NSSlider(value: 1, minValue: bubbleScaleRange.lowerBound, maxValue: bubbleScaleRange.upperBound, target: nil, action: nil)
    let animPrev = PixelArrow(pointsRight: false), animNext = PixelArrow(pointsRight: true)   // Bubble tab: which animation sits behind the bubble
    let allChip = PixelButton(title: "ALL")   // Bubble tab: "All animations" scope switch
    let bubbleState = NSTextField(labelWithString: "Default")
    var bubbleAll: Bool = (UserDefaults.standard.object(forKey: "bubbleAll") as? Bool) ?? true
    let scaleLabel = NSTextField(labelWithString: "Bubble size")
    let scaleValue = NSTextField(labelWithString: "1.0×")
    var scaleChanged = false
    override var mouseDownCanMoveWindow: Bool { false }   // the window drags by its background: a drag on the picture moves the bubble instead
    var dragging = false
    static let bubbleK: CGFloat = 3.3   // stage points per menu bar point: the sprite, the bubble and the canvas all use this one scale
    // The menu bar canvas: the strip of the screen the buddy's window shows, drawn to the same scale as everything in it (and clipping like it).
    let canvas = CALayer()
    var frameLine = CAShapeLayer(), barTag = CATextLayer()
    var showBar = UserDefaults.standard.object(forKey: "previewBar") as? Bool ?? true   // the canvas guide can be switched off to see the buddy unframed
    let barToggle = PixelToggle(label: "TOGGLE WINDOW")   // icon only: shows or hides the window guide
    let sizeBar = PixelSlider(label: "SIZE", range: sizeRange)   // vertical, on the right of the stage; its label also carries the overlap readout
    let stripPrev = PixelArrow(pointsRight: false)
    let stripNext = PixelArrow(pointsRight: true)
    var barPt: CGFloat { CGFloat(LookSolver.barPt) }   // window bottom to screen top
    var sizePt: CGFloat = 48, offsetPt: CGFloat = 0
    var sizeChanged = false, offsetChanged = false
    var shiftFrac: Double = 0, shiftChanged = false   // sideways shift of the picture, as a fraction of its width
    let moveButton = PixelButton(title: "MOVE")
    var moveMode = false
    var moveDrag: (p: CGPoint, off: CGFloat, shift: Double)?
    var curPicture: Sprite?
    // Every variation (animation) has its own size, height and bubble: edits belong to the one showing and are kept per variation.
    struct Look { var size: Double, offset: Double, bx: Double, by: Double, bs: Double, face: Int, flip: Bool = false, dx: Double = 0 }
    var looks: [String: Look] = [:]        // saved looks of this buddy's variations, plus the ones edited and not yet saved
    var faceEdited: Set<String> = []      // variations whose direction was turned (only those change the bar's walking angle)
    var dirtyLooks: Set<String> = []       // variations edited since the last Save
    // Group editing: the animations ticked on their tiles are edited together. A change to the one showing (size as a ratio, height / sideways
    // place / bubble as a shift, speed as a ratio, bubble flip) is carried over to every other member, so the whole set moves as one.
    var groupKeys: Set<String> = [] { didSet { refreshGroupChip(); strip.setGroup(groupKeys); refreshSyncButton() } }   // the selection: edits apply to all of it
    // Events pane: which animation this Pokémon plays for each moment. Edited as a draft; Save stores it.
    let eventsPanel = EventsPanel()
    var eventDraft: [String: String] = [:]
    var thumbs: [String: CGImage] = [:]       // tile-ready pictures for the Events pickers (true size next to Walk)
    var thumbSrc: [String: CGImage] = [:]     // each animation's first picture at 96 px
    var tileWork: DispatchWorkItem?
    var syncBase: Look?, syncSpeed: Double = 1
    let groupChip = PixelButton(title: "GROUP ALL")
    let offsetBar = PixelSlider(label: "HEIGHT", range: offsetRange, tint: NSColor(srgbRed: 0.10, green: 0.62, blue: 0.68, alpha: 1))   // vertical, on the left
    var wideFactor: CGFloat = 1   // width of the picture's working canvas over the picture's own width (1 = none)
    var fitInfo: (frameW: CGFloat, frameH: CGFloat, walkH: CGFloat, ratio: CGFloat) = (1, 1, 1, 1)
    var dragStart: (p: CGPoint, dx: CGFloat, dy: CGFloat)?
    // The turntable: a ring on the platform's rim with one knob. Drag the knob round the ring; it snaps to each direction the animation really
    // has art for and clicks the trackpad at every stop. The back half of the ring runs behind the buddy, so it can be turned without a handle in the way.
    let dialLayer = CALayer()
    let dialKnob = CALayer()
    static let diskFrac: CGFloat = 0.54   // the platform / menu bar canvas width as a share of the stage (leaves the right margin for the metrics)
    var dialTrack: CAShapeLayer?
    var dialBar: CALayer?
    var dialTicks: [Int: CALayer] = [:]
    var dialChevrons: [(layer: CALayer, out: CGPoint)] = []
    var dialCaptions: [CATextLayer] = []
    let dialChip = CALayer(), dialChipText = CATextLayer()
    var dialFocused = false, ringHover = false, handleHover = false
    let dialAX = DialAXElement()
    // The size metrics in the right margin
    struct GuideInfo { var headY: Double, lowY: Double, gap: Double, overlap: Double, height: Double, gapWarn: Bool, sinkWarn: Bool, headPic = "", ovPic = "", pictures = 1 }
    // The readout measures the WORST picture (what `LookSolver.fitSize` enforces), not the one on stage: the per-picture set is built once per animation and file (off the main thread) and cached.
    var fitPicsCache: [String: (pics: [LookSolver.FitPic], count: Int)] = [:]
    var fitPicsPending: Set<String> = []
    var guideInfo: GuideInfo?
    let guideLayer = CALayer()
        var lastGuideSig: [CGFloat]?
    var dialAvail: Set<Int> = [2]
    var dialDragging = false
    /// A pixel arrow pointing right (symmetric top to bottom); the knob turns it to point outward from the platform.
    static let arrowKnob: CGImage? = {
        let rows = ["......kk....", "......krk...", "kkkkkkkrrk..", "krrrrrrrrrk.", "krrrrrrrrrrk", "krrrrrrrrrk.", "kkkkkkkrrk..", "......krk...", "......kk...."]
        guard let ctx = CGContext(data: nil, width: 12, height: 9, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (y, row) in rows.enumerated() { for (x, ch) in row.enumerated() where ch != "." {
            if ch == "k" { ctx.setFillColor(red: 0.16, green: 0.10, blue: 0.14, alpha: 1) } else { ctx.setFillColor(red: 0.94, green: 0.20, blue: 0.22, alpha: 1) }
            ctx.fill(CGRect(x: x, y: 8 - y, width: 1, height: 1)) } }
        return ctx.makeImage()
    }()
    let prevBuddy = PixelArrow(pointsRight: false)
    let nextBuddy = PixelArrow(pointsRight: true)
    let nameLabel = PixelPlate()
    let saveButton = PixelButton(title: "SAVE TO MENU BAR")   // drawn as a floppy disk, with an orange dot while something is unsaved
    let syncButton = PixelButton(title: "SYNC SMART SETTINGS")   // drawn as the two rotating arrows
    // Frame editor ("EDIT SPRITE FRAMES"): the pictures of one animation as a timeline, to delete, duplicate and choose where it starts and stops.
    let undoButton = PixelButton(title: "UNDO")
    let redoButton = PixelButton(title: "REDO")
    struct FrameSnap { var seq: [Int], adj: [[Double]], start: Int, end: Int, sel: Int }
    var undoStack: [FrameSnap] = [], redoStack: [FrameSnap] = []
    let dupButton = PixelButton(title: "COPY")      // icons: see init
    let delButton = PixelButton(title: "DELETE")
    let pictureReadout = NSTextField(labelWithString: ""), playsReadout = NSTextField(labelWithString: "")
    let scaleChip = ScaleChip()        // "120%" or "120% moved": click resets the picture
    var edHandles: [CALayer] = []      // the four corner squares that scale the picture
    var scaleDrag: (anchor: CGPoint, d0: CGFloat, s0: Double)?
    var dragPushed = false             // one undo step per drag, taken on the first movement
    let frameStrip = FilmStripView(frame: .zero)
    var editing = false
    var edSeq: [Int] = [], edStart = 0, edEnd = 0, edSel = 0
    var edAdj: [[Double]] = []          // per position: scale, dx, dy (see FrameEdit)
    let playButton = PixelButton(title: "PLAY")
    let resetFrameButton = PixelButton(title: "RESET")
    var playing = false
    var rangeFresh = false
    // Edit priority (bubble tab): the reaction types as a stack to drag into the order the bar should favour.
    let priorityButton = PixelButton(title: "EDIT PRIORITY")
    let priStack = PriorityStack(frame: .zero)
    let priReset = PixelButton(title: "RESET SYMBOL")
    let priNote = NSTextField(labelWithString: "")   // only holds the text; it is printed on the status line
    var priEditing = false
    var priOrder: [Walker.Reaction] = [], priOriginal: [Walker.Reaction] = []
    var priHiddenViews: [NSView] = [], priHiddenLayers: [CALayer] = []
    var edSpeed0 = 1.0   // the animation's speed when the editor opened
    var playMonitor: Any?
    var frameDrag: (p: CGPoint, dx: Double, dy: Double)?
    var edFrames: Sprite?
    var edOriginal = FrameEdit(seq: [], start: 0, end: 0, adj: [])
    var edKey = ""                   // the key the open editor's edit is stored under (per direction, see artSource)
    var edMirrored = false            // the picture on screen is the mirror row's art, flipped
    var edHidden: [(NSView, Bool)] = []
    // The footer: one tool row of fixed 44x28 icon buttons (left: context action, centre: the bubble tab's size, right: groups laid out from an array,
    // never by hand-added offsets) and one status line under it.
    let rowH: CGFloat = 44, statusH: CGFloat = 16, btnW: CGFloat = 44, btnH: CGFloat = 28, btnGap: CGFloat = 6, groupGap: CGFloat = 14
    var footerH: CGFloat { 8 + rowH + 2 + statusH + 4 }
    let dividers: [NSView] = (0..<3).map { _ in
        let v = NSView(); v.wantsLayer = true; v.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.3).cgColor; v.isHidden = true; return v }
    var noteTimer: DispatchWorkItem?
    var lastSaid = ""
    // Interaction state (selection, Auto / Custom, staged undo, drag, tours).
    var bubbleEditedKeys: Set<String> = [], bubbleUncustom: Set<String> = [], savedBubbleCustom: Set<String> = []   // variations whose bubble was moved / put back to the bar's since the last Save; the saved list
    var customStaged: Set<String> = [], autoStaged: Set<String> = []   // animations edited by hand / reset to Auto since the last Save
    struct LookSnap { var looks: [String: Look]; var dirty: Set<String>; var custom: Set<String>; var auto: Set<String>; var speeds: [String: Double]; var group: Set<String> }
    var lookUndo: [LookSnap] = [], lookRedo: [LookSnap] = []
    var lastPush: (kind: String, at: Date)?
    var paused = false
    var onion = UserDefaults.standard.object(forKey: "onionSkin") as? Bool ?? true   // the Walk picture faintly behind other animations
    var selAnchor: String?
    var toastAction: (title: String, run: () -> Void)?
    var pendingLeave: (() -> Void)?
    var savedCache: [String: [Double]] = [:], autoCache: [String: [Double]] = [:], userSizedCache = false
    let actionsButton = PixelButton(title: "ACTIONS")
    let revertButton = PixelButton(title: "REVERT")
    let helpButton = PixelButton(title: "?")
    let shinyButton = PixelButton(title: "*")   // Shiny: alternate colours (hidden when the buddy has no shiny art)
    var tourReplay = false   // a replay never touches the first-run pref
    let onionToggle = PixelToggle(label: "ONION SKIN")
    let unsavedBar = NSView()
    let tourCard = NSView()
    let tourText = NSTextField(wrappingLabelWithString: "")
    let tourNext = PixelButton(title: "NEXT")
    let tourSkip = PixelButton(title: "SKIP")
    var tourStep = -1
    var readoutHide: DispatchWorkItem?
    let readout = CATextLayer()
    var hoverWork: DispatchWorkItem?, hoverKey: String?, hoverSprite: Sprite?, hoverIdx = 0
    var actionsPop: NSPopover?
    let facingLabel = NSTextField(labelWithString: "")
    var showing = ""
    var typer: Timer?
    var started = false
    override var isFlipped: Bool { true }

    static let reactions: [(title: String, key: String, text: String)] = [
        ("Build passed", "cheer", "%@ cheered! The build passed!"),
        ("Build failed", "sad", "%@ is hurt. The build failed..."),
        ("Drive pulled", "pain", "Ouch! %@ was hurt! A drive was pulled out!"),
        ("Low battery", "sad", "%@ is getting tired. Battery is low!"),
        ("Claude waits", "idle", "%@ is waiting for you. Claude needs an answer!"),
        ("Music", "dance", "%@ is dancing to the music!"),
        ("Bedtime", "sleep", "%@ is fast asleep. Zzz..."),
    ]
    static let moodNames = ["walk": "Walk", "idle": "Idle", "sleep": "Sleep", "cheer": "Hop", "sad": "Hurt", "pain": "Pain", "work": "Charge", "dance": "Dance"]

    init(app: AppDelegate, frame: NSRect) {
        self.app = app
        tabChips = [PixelTab(kind: 0), PixelTab(kind: 1), PixelTab(kind: 2)]
        super.init(frame: frame)
        path = app.spritePath
        loadBarSettings()
        bubbleDX = app.walker.bubbleDX; bubbleDY = app.walker.bubbleDY; bubbleScale = app.walker.bubbleScale
        bubbleLayer.bounds = CGRect(x: 0, y: 0, width: 16 * Self.bubbleK * bubbleScale, height: 16 * Self.bubbleK * bubbleScale)
        applyBubbleLook()
        facing = app.walkRow(for: path)   // opens on what the bar shows: forward by default
        wantsLayer = true
        arena.cornerRadius = 14; arena.cornerCurve = .continuous; arena.masksToBounds = true
        arena.borderWidth = 2; arena.borderColor = NSColor(srgbRed: 0.25, green: 0.22, blue: 0.3, alpha: 1).cgColor
        layer?.addSublayer(arena)
        spriteLayer.magnificationFilter = .nearest
        spriteLayer.minificationFilter = .nearest
        flash.backgroundColor = NSColor.white.cgColor
        flash.opacity = 0
        addSubview(compass); addSubview(dialogue); dividers.forEach { addSubview($0) }
        prevBuddy.onTap = { [weak self] in self?.step(-1) }
        nextBuddy.onTap = { [weak self] in self?.step(1) }
        prevBuddy.setAccessibilityLabel("Previous Pokémon"); nextBuddy.setAccessibilityLabel("Next Pokémon")
        saveButton.icon = PixelButton.floppy; saveButton.dim = true; saveButton.setAccessibilityLabel("Save to menu bar")
        saveButton.onTap = { [weak self] in self?.save() }
        let tips: [(TipView, String)] = [
            (saveButton, Tips.save), (syncButton, Tips.sync), (priorityButton, Tips.editPriority), (playButton, Tips.play),
            (dupButton, Tips.dupFrame), (delButton, Tips.delFrame), (resetFrameButton, Tips.resetFrame), (undoButton, Tips.undo), (redoButton, Tips.redo),
            (priReset, Tips.resetPriority), (flipChip, Tips.flip), (bubbleReset, Tips.resetBubble), (prevBuddy, Tips.prevBuddy), (nextBuddy, Tips.nextBuddy),
            (stripPrev, Tips.prevAnimation), (stripNext, Tips.nextAnimation), (symPrev, Tips.prevSymbol), (symNext, Tips.nextSymbol), (animPrev, Tips.prevAnimation), (animNext, Tips.nextAnimation), (allChip, Tips.allAnimations), (barToggle, Tips.windowGuide),
            (tabChips[0], Tips.tabBuddy), (tabChips[1], Tips.tabBubble), (tabChips[2], Tips.tabReactions), (speedSteps, Tips.speed), (sizeBar, Tips.size),
            (offsetBar, Tips.height), (scaleChip, Tips.scaleChip), (moveButton, Tips.move),
        ]
        for (v, t) in tips { v.tip = t }
        dupButton.onTap = { [weak self] in self?.duplicateFrame() }
        delButton.onTap = { [weak self] in self?.deleteFrame() }
        frameStrip.onTrimBegin = { [weak self] in self?.rangeFresh = true }
        frameStrip.onTrim = { [weak self] s, e in
            guard let self else { return }
            self.stopPlay(); if self.rangeFresh { self.pushUndo(); self.rangeFresh = false }; self.edStart = s; self.edEnd = e
            self.dimTimeline(); self.refreshSave()
        }
        frameStrip.padX = 8
        frameStrip.fitsWidth = true
        frameStrip.onTileWidth = { [weak self] in if self?.editing == true { self?.refreshTimelineImages() } }
        frameStrip.onContext = { [weak self] k, tile, e in self?.showFrameMenu(k, tile, e) }
        scaleChip.onTap = { [weak self] in self?.resetPicture() }
        for f in [pictureReadout, playsReadout] { f.font = .monospacedSystemFont(ofSize: 10, weight: .bold); f.textColor = Theme.inkSoft; f.lineBreakMode = .byClipping }
        playsReadout.alignment = .right
        frameStrip.onPick = { [weak self] k in
            guard let self else { return }
            self.stopPlay(); self.edSel = Int(k) ?? 0; self.frameStrip.select(k); self.showSelected()
        }
        dupButton.symbol = "plus.square.on.square"; dupButton.setAccessibilityLabel("Copy picture")
        delButton.symbol = "trash"; delButton.setAccessibilityLabel("Delete picture")
        resetFrameButton.symbol = "arrow.counterclockwise"; resetFrameButton.setAccessibilityLabel("Reset picture")
        undoButton.symbol = "arrow.uturn.backward"; undoButton.setAccessibilityLabel("Undo")
        redoButton.symbol = "arrow.uturn.forward"; redoButton.setAccessibilityLabel("Redo")
        priorityButton.onTap = { [weak self] in self?.enterPriority() }
        priReset.onTap = { [weak self] in
            guard let self else { return }
            self.priOrder = Walker.defaultPriority; self.priStack.order = self.priOrder.map { $0.rawValue }; self.refreshSave()
        }
        priStack.onReorder = { [weak self] o in self?.priOrder = o.compactMap(Walker.Reaction.init(rawValue:)); self?.refreshSave() }
        priNote.font = .monospacedSystemFont(ofSize: 10, weight: .bold); priNote.textColor = Theme.inkSoft
        priNote.stringValue = "Drag a row up or down. When two things happen at once, the higher one gets the speech bubble."
        priNote.lineBreakMode = .byWordWrapping; priNote.maximumNumberOfLines = 3
        [priorityButton, priStack, priReset].forEach { addSubview($0) }
        [priStack, priReset].forEach { $0.isHidden = true }
        priReset.symbol = "arrow.counterclockwise"; priReset.setAccessibilityLabel("Reset symbol priority")
        priorityButton.symbol = "list.number"; syncButton.setAccessibilityLabel("Re-sync")
        undoButton.onTap = { [weak self] in guard let self else { return }; if self.editing { self.undoEdit() } else { self.undoLooks() } }
        redoButton.onTap = { [weak self] in guard let self else { return }; if self.editing { self.redoEdit() } else { self.redoLooks() } }
        frameStrip.onReorder = { [weak self] from, to in
            guard let self, self.edSeq.indices.contains(from) else { return }
            self.stopPlay(); self.pushUndo()
            let q = self.edSeq.remove(at: from), a = self.edAdj.remove(at: from)
            self.edSeq.insert(q, at: to); self.edAdj.insert(a, at: to)
            self.edSel = to; self.reloadTimeline(); self.showSelected(); self.refreshSave()
        }
        playButton.symbol = "play.fill"; playButton.setAccessibilityLabel("Play")
        playButton.onTap = { [weak self] in self?.playing == true ? self?.stopPlay() : self?.startPlay() }
        resetFrameButton.onTap = { [weak self] in self?.resetPicture() }
        playButton.setAccessibilityLabel("Play")
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, undoButton, redoButton, pictureReadout, playsReadout, scaleChip].forEach { addSubview($0) }
        [dupButton, delButton, resetFrameButton, frameStrip, playButton, pictureReadout, playsReadout, scaleChip].forEach { $0.isHidden = true }
        syncButton.symbol = "arrow.triangle.2.circlepath"
        syncButton.onTap = { [weak self] in self?.resyncCommand() }
        addSubview(syncButton)
        [prevBuddy, nextBuddy, nameLabel, saveButton].forEach(addSubview)
        nameLabel.onChange = { [weak self] in self?.needsLayout = true }
        prevBuddy.isHidden = true; nextBuddy.isHidden = true   // no previous / next Pokémon buttons here (the arrow comes back only as the editors' Back)
        facingLabel.font = .monospacedSystemFont(ofSize: 9, weight: .heavy); facingLabel.textColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.95); facingLabel.alignment = .center
        facingLabel.wantsLayer = true; facingLabel.drawsBackground = false
        facingLabel.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.92).cgColor; facingLabel.layer?.cornerRadius = 3
        facingLabel.isHidden = true; addSubview(facingLabel)   // kept for the self-test, not shown
        speedSteps.onChange = { [weak self] v in
            guard let self else { return }
            self.pushLookUndo("speed"); self.speeds[self.key] = v     // remembered for this animation of this Pokémon (and saved with the button)
            self.spriteLayer.speed = Float(v)
            self.refreshSave()
        }
        addSubview(speedSteps)
        for i in 0..<3 {   // edit the character (its silhouette) or the bubble (its black speech bubble)
            let c = tabChips[i]
            c.onTap = { [weak self] in self?.setTab(i) }
            c.frame.size = NSSize(width: 52, height: 34)
            addSubview(c)
        }
        barToggle.isOn = showBar; barToggle.symbol = "rectangle.dashed"
        barToggle.onTap = { [weak self] in
            guard let self else { return }
            self.showBar.toggle(); UserDefaults.standard.set(self.showBar, forKey: "previewBar")
            self.barToggle.isOn = self.showBar
            self.applyBar(animated: true)
        }
        addSubview(barToggle)
        strip.onPick = { [weak self] k in self?.pick(k) }
        strip.onGhost = { [weak self] k in self?.toggleGhost(k) }
        strip.onSelect = { [weak self] k, m in self?.selectAnimation(k, m) }
        strip.onHover = { [weak self] k, on in self?.hoverPlay(k, on) }
        strip.onContext = { [weak self] k, tile, e in self?.showTileMenu(k, tile, e) }
        strip.onDouble = { [weak self] k in self?.resetToAuto([k]) }
        addSubview(strip)
        stripPrev.onTap = { [weak self] in self?.stepAnimation(-1) }
        stripNext.onTap = { [weak self] in self?.stepAnimation(1) }
        addSubview(stripPrev); addSubview(stripNext)
        sizeBar.onChange = { [weak self] v in
            guard let self else { return }
            self.pushLookUndo("size"); self.sizePt = CGFloat(v); self.sizeChanged = true; self.refreshSave()
            CATransaction.begin(); CATransaction.setDisableActions(true); self.fit(); CATransaction.commit()
        }
        sizeBar.unit = "pt"
        sizeBar.onStateTap = { [weak self] in guard let self else { return }; self.resetToAuto(self.selectedKeys) }
        addSubview(sizeBar)
        bubbleReset.onTap = { [weak self] in
            guard let self else { return }
            if self.key != "walk", !(self.tab == 1 && self.bubbleAll) {   // a variation goes back to following the bar's bubble
                let w = self.looks["walk"] ?? self.baseLook(for: "walk")
                self.bubbleDX = CGFloat(w.bx); self.bubbleDY = CGFloat(w.by); self.bubbleFlip = w.flip; self.bubbleChanged = true
                self.applyScale(CGFloat(w.bs))
            } else {   // the walk (= the bar's own bubble), or all animations: the bar's bubble goes back to the default spot
                self.bubbleDX = 0; self.bubbleDY = 0; self.bubbleFlip = false; self.bubbleChanged = true
                self.applyScale(1)
                if self.key != "walk" { var w = self.looks["walk"] ?? self.baseLook(for: "walk"); w.bx = 0; w.by = 0; w.bs = 1; w.flip = false; self.looks["walk"] = w; self.dirtyLooks.insert("walk") }
            }
            self.syncBase = self.draftLook
            CATransaction.begin(); CATransaction.setDisableActions(true); self.applyBubbleLook(); self.placeBubble(); self.fit(); CATransaction.commit()
            self.refreshSave()
        }
        bubbleReset.symbol = "arrow.counterclockwise"; bubbleReset.setAccessibilityLabel("Reset bubble position"); bubbleReset.frame.size = NSSize(width: 44, height: 28)
        addSubview(bubbleReset)
        symStrip.onPick = { [weak self] n in self?.pickSymbol(n) }
        addSubview(symStrip); buildSymbols()
        symPrev.onTap = { [weak self] in self?.stepSymbol(-1) }; symNext.onTap = { [weak self] in self?.stepSymbol(1) }
        addSubview(symPrev); addSubview(symNext)
        animPrev.onTap = { [weak self] in self?.stepAnimation(-1) }; animNext.onTap = { [weak self] in self?.stepAnimation(1) }
        allChip.symbol = "rectangle.stack"; allChip.setAccessibilityLabel("All animations"); allChip.isOn = bubbleAll
        allChip.switchTint = (ToggleControl.ballRed, NSColor(srgbRed: 0.35, green: 0.28, blue: 0.30, alpha: 0.9))   // red = every animation gets the bubble; grey = only this one; never teal
        allChip.setAccessibilityValue(bubbleAll ? "on" : "off")
        allChip.onTap = { [weak self] in self?.toggleBubbleAll() }
        bubbleState.font = .monospacedSystemFont(ofSize: 9, weight: .heavy); bubbleState.alignment = .center; bubbleState.textColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 0.85)
        [animPrev, animNext, allChip, bubbleState].forEach { addSubview($0) }
        bubbleState.toolTip = Tips.bubbleState
        flipChip.onTap = { [weak self] in
            guard let self else { return }
            self.pushLookUndo("flip"); self.bubbleFlip.toggle(); self.bubbleChanged = true; self.refreshSave()
            CATransaction.begin(); CATransaction.setDisableActions(true); self.applyBubbleLook(); self.fit(); CATransaction.commit()
        }
        flipChip.symbol = "flip.horizontal.fill"; flipChip.setAccessibilityLabel("Flip bubble"); flipChip.frame.size = NSSize(width: 44, height: 28)
        addSubview(flipChip)
        groupChip.symbol = "checkmark.square"; groupChip.setAccessibilityLabel("Select all animations")
        groupChip.tip = Tips.selectAll
        groupChip.onTap = { [weak self] in guard let self else { return }; self.groupKeys.count > 1 ? self.clearSelection() : self.selectAll() }
        addSubview(groupChip)
        actionsButton.symbol = "ellipsis.circle"; actionsButton.setAccessibilityLabel("Actions")
        actionsButton.tip = Tips.actions
        actionsButton.onTap = { [weak self] in self?.showActions() }
        addSubview(actionsButton); actionsButton.isHidden = true   // retired: its items live on the left row and in Settings > Looks
        revertButton.symbol = "arrow.uturn.backward.circle"; revertButton.setAccessibilityLabel("Revert")
        revertButton.onTap = { [weak self] in self?.revertTapped() }
        addSubview(revertButton)
        onionToggle.symbol = "square.on.square.dashed"; onionToggle.isOn = onion
        onionToggle.tip = Tips.onion
        onionToggle.onTap = { [weak self] in
            guard let self else { return }
            self.onion.toggle(); UserDefaults.standard.set(self.onion, forKey: "onionSkin"); self.onionToggle.isOn = self.onion
            self.refreshGhosts(); self.fit()
        }
        addSubview(onionToggle)
        readout.fontSize = 10; readout.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .heavy); readout.alignmentMode = .center; readout.contentsScale = 2
        readout.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.92).cgColor; readout.cornerRadius = 4; readout.isHidden = true
        unsavedBar.wantsLayer = true; unsavedBar.layer?.backgroundColor = NSColor(srgbRed: 0.99, green: 0.93, blue: 0.80, alpha: 1).cgColor; unsavedBar.layer?.cornerRadius = 8; unsavedBar.isHidden = true
        addSubview(unsavedBar)
        tourCard.wantsLayer = true; tourCard.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.14, alpha: 0.96).cgColor; tourCard.layer?.cornerRadius = 8; tourCard.isHidden = true
        tourText.font = .monospacedSystemFont(ofSize: 11, weight: .semibold); tourText.textColor = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.86, alpha: 1); tourText.maximumNumberOfLines = 3
        tourNext.onTap = { [weak self] in self?.tourAdvance() }
        tourSkip.onTap = { [weak self] in self?.endTour() }
        helpButton.onTap = { [weak self] in self?.replayTour() }; helpButton.tip = Tips.replayTour; helpButton.setAccessibilityLabel("Replay the tour")
        addSubview(helpButton)
        shinyButton.symbol = "sparkles"; shinyButton.tip = Tips.shiny; shinyButton.setAccessibilityLabel("Shiny: alternate colours")
        shinyButton.onTap = { [weak self] in guard let self, let p = self.path else { return }; self.app.setShiny(!self.app.isShiny(p), for: p) }
        addSubview(shinyButton)
        NotificationCenter.default.addObserver(forName: .shinyChanged, object: nil, queue: .main) { [weak self] _ in self?.shinyRefresh() }
        tourCard.addSubview(tourText); tourCard.addSubview(tourNext); tourCard.addSubview(tourSkip); addSubview(tourCard)
        eventsPanel.onChange = { [weak self] id, key in
            guard let self else { return }
            self.eventDraft[id] = key
            self.refreshSave()
        }
        setTab(0)
        moveButton.isHidden = true   // its job moved: drag the buddy
        offsetBar.onChange = { [weak self] v in
            guard let self else { return }
            self.pushLookUndo("offset"); self.offsetPt = CGFloat(v); self.offsetChanged = true; self.refreshSave()
            CATransaction.begin(); CATransaction.setDisableActions(true); self.fit(); CATransaction.commit()
        }
        addSubview(offsetBar); offsetBar.isHidden = true   // height is set by dragging the buddy (MOVE)
        moveButton.symbol = "hand.draw.fill"; moveButton.setAccessibilityLabel("Move"); moveButton.tip = Tips.move
        moveButton.onTap = { [weak self] in self?.moveMode == true ? self?.exitMove() : self?.enterMove() }
        addSubview(moveButton)
        loadSpeeds()
        loadBarSettings()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Help on right-click (or Ctrl-click): a one-line bubble; animation tiles get a small menu with Help as its last row

    var helpMonitor: Any?
    var menuHolders: [MenuAction] = []
    let topH: CGFloat = 40
    let groundH: CGFloat = 74     // the dark ground band under the platform: just tall enough for the animation strip
    var groundTop: CGFloat { sceneH - groundH }
    var floorY: CGFloat { groundTop * 0.82 }   // the platform's centre line
    /// The scene takes the height the controls below it leave over (no empty space under the window), never less than 250.
    var sceneH: CGFloat { max(250, bounds.height - (topH + footerH)) }

    override func layout() {
        super.layout()
        let w = bounds.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        arena.frame = CGRect(x: 0, y: topH, width: w, height: sceneH)
        flash.frame = arena.bounds
        paintArena()
        placeSprite()
        CATransaction.commit()
        // Header zone (40 pt): the name on the left, the three tabs in the centre, Save on the right.
        prevBuddy.frame = NSRect(x: 0, y: 5, width: 28, height: 30)
        let backArrow = editing || priEditing   // the arrow beside the name only exists as the editors' Back
        let nameX: CGFloat = backArrow ? 34 : 0, nameMax = max((w - 160) / 2 - 8 - nameX, 60)   // up to the tab chips
        let onBubble = tab == 1 && !backArrow   // Bubble tab: [<] ANIMATION [>] [shiny]
        let arrowW: CGFloat = 22, arrowGap: CGFloat = 2
        shinyButton.isHidden = backArrow || !app.hasShinyArt(path)
        shinyButton.isOn = app.isShiny(path)
        if onBubble {
            let plateMax = max(nameMax - 2 * (arrowW + arrowGap) - (shinyButton.isHidden ? 0 : 36), 40)
            animPrev.frame = NSRect(x: 0, y: 3, width: arrowW, height: 34)
            nameLabel.frame = NSRect(x: arrowW + arrowGap, y: 5, width: min(max(nameLabel.idealWidth, 60), plateMax), height: 26)
            animNext.frame = NSRect(x: nameLabel.frame.maxX + arrowGap, y: 3, width: arrowW, height: 34)
            nextBuddy.frame = NSRect(x: 164, y: 5, width: 28, height: 30)
            shinyButton.frame = NSRect(x: animNext.frame.maxX + 6, y: 5, width: 30, height: 30)
        } else {
            nameLabel.frame = NSRect(x: nameX, y: 5, width: min(max(nameLabel.idealWidth, 60), nameMax), height: 26)
            nextBuddy.frame = NSRect(x: 164, y: 5, width: 28, height: 30)
            shinyButton.frame = NSRect(x: nameLabel.frame.maxX + 6, y: 5, width: 30, height: 30)
        }
        saveButton.frame = NSRect(x: w - 36 - 44, y: 5, width: 44, height: 30)
        revertButton.frame = NSRect(x: w - 36 - 44 - 6 - 44, y: 5, width: 44, height: 30)
        revertButton.isHidden = backArrow || !hasUnsaved
        helpButton.frame = NSRect(x: w - 30, y: 5, width: 30, height: 30); helpButton.isHidden = backArrow
        tabChips[0].frame.origin = NSPoint(x: (w - 160) / 2, y: 3)
        tabChips[1].frame.origin = NSPoint(x: tabChips[0].frame.minX + 54, y: 3)
        tabChips[2].frame.origin = NSPoint(x: tabChips[0].frame.minX + 108, y: 3)
        eventsPanel.frame = NSRect(x: 0, y: topH, width: w, height: sceneH)
        // Stage zone: only what acts on the picture.
        compass.isHidden = true
        compass.forwardEast = !Self.walksWest(facing)
        compass.frame = NSRect(x: 12, y: topH + 10, width: 96, height: 16)
        undoButton.isHidden = tab == 2 || priEditing; redoButton.isHidden = undoButton.isHidden   // placed by the footer, left of Re-sync
        barToggle.frame = NSRect(x: 10, y: topH + 10, width: 28, height: 24)   // the window guide, icon only
        onionToggle.frame = NSRect(x: 44, y: topH + 10, width: 28, height: 24)   // onion skin, beside it
        onionToggle.isHidden = tab != 0 || editing || priEditing
        speedSteps.frame = NSRect(x: w - 104 - 8, y: topH + 8, width: 104, height: 34)
        priorityButton.frame = NSRect(x: w - 8 - btnW, y: topH + 8, width: btnW, height: btnH)   // Bubble tab: the stage corner the speed steps use on the Buddy tab
        let barH = min(140, sceneH * 0.4), barY = max(topH + groundTop * 0.5 - barH / 2, topH + 8 + 34 + 6)   // short bars, centred on the sides of the scene, clear of the speed dial
        sizeBar.frame = NSRect(x: w - 60, y: barY, width: 52, height: barH)
        offsetBar.frame = NSRect(x: 8, y: barY, width: 36, height: barH)
        let fw: CGFloat = 140   // the facing plate: fixed width, centred at the top of the stage
        facingLabel.frame = NSRect(x: (w - fw) / 2, y: topH + 14, width: fw, height: 15)
        let bandY = topH + groundTop + (groundH - 50) / 2    // the animation strip sits in the ground band
        stripPrev.frame = NSRect(x: 8, y: bandY + 8, width: 22, height: 34); stripNext.frame = NSRect(x: w - 8 - 22 - 0, y: bandY + 8, width: 22, height: 34)
        strip.frame = NSRect(x: 36, y: bandY, width: w - 72, height: 50)
        symPrev.frame = NSRect(x: 8, y: bandY + 8, width: 22, height: 34); symNext.frame = stripNext.frame   // the symbol strip mirrors the animation strip
        symStrip.frame = NSRect(x: 36, y: bandY, width: w - 72, height: 50)
        if editing {   // the timeline: Play on its left, the strip filling the rest of the ground band
            playButton.frame = NSRect(x: 10, y: bandY + 4, width: 46, height: 42)
            frameStrip.frame = NSRect(x: 64, y: bandY, width: max(w - 64 - 12, 40), height: 50)
        } else { frameStrip.frame = strip.frame }
        priStack.frame = NSRect(x: 70, y: topH + (sceneH - (4 * PriorityStack.rowH + 3 * PriorityStack.gap)) / 2, width: w - 140, height: 4 * PriorityStack.rowH + 3 * PriorityStack.gap)
        if editing { placeEditedSprite() }
        layoutFooter(w)
        rebuildGuides()
    }

    // MARK: First-run tour (three coach marks)

    static let tourSteps = [
        "Drag the buddy to place it. Pinch or scroll over it to resize. Double-click it to go back to Auto.",
        "Click animations to edit them. Cmd-click or Shift-click to edit several. Right-click one for its frames.",
        "Save keeps your changes (⌘S), Revert drops them. The Re-sync button refits looks.",
    ]
    /// The save button shows the floppy (faint when nothing is unsaved); a progress circle and a tick play while saving.
    var savingNow = false
    // MARK: The turntable

    static let dialVectors: [(CGFloat, CGFloat)] = [(0, 1), (0.7071, 0.7071), (1, 0), (0.7071, -0.7071), (0, -1), (-0.7071, -0.7071), (-1, 0), (-0.7071, 0.7071)]   // row -> direction on the rim (0 faces you)
    /// Sizes and places the buddy and the bubble inside the canvas at the shared scale: the buddy `sizePt` tall, standing `offsetPt` above the
    /// canvas floor, the bubble 16 x `bubbleScale` points with its tail over the middle and its bottom `min(size, room) - 17 + dy` above the feet
    /// (the same formula the real bubbles use).
    // MARK: Ghost overlays (align animations against each other)

    var ghostKeys: Set<String> = []                      // variations shown translucent in every stage; gone when the window closes
    var ghostPics: [String: (image: CGImage, flip: Bool, w: CGFloat, h: CGFloat, ratio: CGFloat)] = [:]
    var ghostLayers: [String: CALayer] = [:]

    static let symbolNames = ["exclaim", "question", "dots", "heart", "note", "spark", "check", "cross", "bolt", "frown", "hourglass", "rocket", "merge", "conflict", "bell", "trophy", "headphones", "drive", "hot", "memory"]
    /// The real buddy changed (a pick elsewhere): the preview keeps what it shows.
    var skyShown: AppDelegate.SkyPhase?
    var framesReport = ""
}
