import AppKit

/// "Help & Symbols": one fixed-size window that explains every icon, bubble and look the buddy can show.
/// Built when opened, freed when closed (like the settings panel); it only has a close button and cannot be resized.
final class HelpWindowController: NSObject, NSWindowDelegate {
    static let shared = HelpWindowController()
    private(set) var window: NSWindow?

    private static let size = NSSize(width: 560, height: 640)

    func show() {
        if let w = window {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "WindowWalker Help"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true   // close only
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.contentView = HelpContent(frame: NSRect(origin: .zero, size: Self.size))
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil   // free the images
        window = nil
    }
}

// MARK: - Content

private struct HelpItem {
    var icon: NSImage
    var title: String
    var detail: String
}

private struct HelpSection {
    var title: String
    var blurb: String
    var items: [HelpItem]
}

/// A bubble's frame and glyph drawn together, blown up with crisp pixels.
private func bubbleImage(_ art: BubbleArt?, scale: CGFloat = 3) -> NSImage {
    let side = 16 * scale
    return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
        guard let art, let ctx = NSGraphicsContext.current?.cgContext else { return true }
        ctx.interpolationQuality = .none
        ctx.draw(art.frame, in: rect)
        ctx.draw(art.glyph, in: rect)
        return true
    }
}

private func symbolImage(_ name: String) -> NSImage {
    let side: CGFloat = 48
    return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
        let cfg = NSImage.SymbolConfiguration(pointSize: 26, weight: .regular).applying(.init(paletteColors: [.secondaryLabelColor]))
        guard let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return true }
        let r = NSRect(x: (rect.width - s.size.width) / 2, y: (rect.height - s.size.height) / 2, width: s.size.width, height: s.size.height)
        s.draw(in: r)
        return true
    }
}

private func ballImage(_ state: BallState) -> NSImage {
    let ball = pokeballIcon(side: 34, state: state)
    return NSImage(size: NSSize(width: 48, height: 48), flipped: false) { rect in
        ball.draw(in: NSRect(x: (rect.width - 34) / 2, y: (rect.height - 34) / 2, width: 34, height: 34))
        return true
    }
}

private func sections() -> [HelpSection] {
    func b(_ a: BubbleArt?, _ t: String, _ d: String) -> HelpItem { HelpItem(icon: bubbleImage(a), title: t, detail: d) }
    func aw(_ i: AwarenessIcon, _ t: String, _ d: String) -> HelpItem { b(Bubble.awareness(i), t, d) }
    return [
        HelpSection(title: "The panel", blurb: "Click the pokéball in the menu bar. Right-click it for About, Help and Quit.", items: [
            HelpItem(icon: symbolImage("star"), title: "Pin star", detail: "Keeps this buddy in Quick Swap (six at most). Click again to unpin."),
            HelpItem(icon: ballImage(.out), title: "Buddies", detail: "The pokéball opens the list of every buddy. Click one to swap; tap the star on a row to pin it. Esc or Back returns."),
            HelpItem(icon: symbolImage("gearshape.fill"), title: "Studio and settings", detail: "Settings… in the footer (Cmd-,) opens the settings window and the studio; right-click a Quick Swap tile for Edit looks…. Click the portrait to flip it to its Pokédex card (Pokémon only). While it sleeps, a click wakes it."),
            HelpItem(icon: symbolImage("square.grid.3x3"), title: "Quick Swap", detail: "Click to swap, drag to reorder, drag out to remove, right-click for more, Cmd-1 to Cmd-6 swap from the keyboard."),
            HelpItem(icon: symbolImage("slider.horizontal.3"), title: "Controls", detail: "Speed (click the turtle or hare to jump to the ends, double-click to reset) and one row of icons: Roam, Shiny, Sound, Sleep at night, Default portal and, after a divider, Sync. Hover an icon for its name; red means on, and Focus shows the minutes left. Default portal only appears on a Mac with a notch."),
            HelpItem(icon: symbolImage("cpu"), title: "System", detail: "CPU, memory, network and battery. Click the header to fold it, a tile to open Activity Monitor, the network line to copy your address."),
            HelpItem(icon: symbolImage("arrow.counterclockwise"), title: "Reset buddy", detail: "Settings > Settings > Data. Clears every bubble and animation in progress and sends the buddy out fresh. Your looks, settings, stats and Stay awake are not touched."),
            HelpItem(icon: symbolImage("power"), title: "Settings, Hide buddy, Quit", detail: "The slim row at the bottom (Cmd-, and Cmd-Q work too). While the buddy rests, the header offers Send out."),
        ]),
        HelpSection(title: "The pokéball in the menu bar", blurb: "Click it for the panel. Right-click for About, Help and Quit.", items: [
            HelpItem(icon: ballImage(.out), title: "Red ball", detail: "Your buddy is out, walking the menu bar. Pokémon that have a Rotate animation spin as they come out of the ball."),
            HelpItem(icon: ballImage(.home), title: "Grey ball", detail: "Your buddy is resting in its ball: switched off, or hiding because your camera or microphone is in use."),
            HelpItem(icon: ballImage(.asleep), title: "Ball with a “z”", detail: "Your buddy is asleep. Use Nap now in Bedtime & calendar to wake it, or wait for wake time."),
        ]),
        HelpSection(title: "Shiny and sound", blurb: "Two small extras.", items: [
            b(Bubble.shinyArt, "Shiny", "A Pokémon with shiny art can wear its alternate colours: Settings > Looks > Shiny version, or the sparkle beside its name in the studio. About 1 in 512 times a buddy appears, it turns up shiny by luck, with a burst of stars and this bubble, and the Pokédex remembers it with a star. Luck is never saved as your setting."),
            HelpItem(icon: symbolImage("hare"), title: "Wild Pokémon", detail: "Now and then a wild one turns up on the bar with a card under it. Press FIGHT to battle it with your buddy, throw a ball to catch it (weaker is easier), or Run. Keys 1-4, B and R work once you have clicked the box. As it strikes, click the box (or press Space) to dodge and take less damage. When you throw, a ring closes on it again and again: click while it is small for better odds. A knocked-out Pokémon gets one last throw, or let it go. 5 Poke Balls a day, a Great Ball per long Focus, a Master Ball per trophy. Set it up in Reactions > Wild Pokémon."),
            HelpItem(icon: symbolImage("speaker.wave.2"), title: "Sound blips", detail: "Off until you switch them on in Reactions > Sound. Tiny 8-bit sounds for Claude finishing or needing you, errors and warnings, greetings and a lucky shiny, made on the spot (no audio files), at most one every 2 seconds. They stay quiet in meetings, while the screen is locked, at bedtime, during a Focus, while the microphone is in use and, unless you turn that off, while other audio plays."),
        ]),
        HelpSection(title: "Size and the bar", blurb: "How the app sizes a buddy it has not been told a size for.", items: [
            HelpItem(icon: symbolImage("arrow.down.to.line"), title: "Overlap below the bar", detail: "How far the buddy's lowest pixel may hang below the yellow “menu bar ends” line, as a share of its own height (10%: a 40 pt buddy hangs at most 4 pt). It does not depend on the buddy's shape. The old area-based measure is gone."),
        ]),
        HelpSection(title: "The preview studio", blurb: "Three zones: the header (name, the three tabs, Revert and Save), the stage, and one tool row with a status line under it.", items: [
            HelpItem(icon: symbolImage("hand.draw"), title: "Drag and handles", detail: "Drag the buddy to move it (Shift keeps it on the vertical). Pinch on the trackpad or scroll over it to resize from the feet. While you drag, the animation stands on its first picture with the Walk faintly behind it. Double-click the buddy to go back to Auto. Arrow keys nudge 1 pt (Shift 5), + and - resize, Space plays or pauses, [ and ] step the animations."),
            HelpItem(icon: symbolImage("checkmark.square"), title: "Selecting animations", detail: "Click an animation to edit it. Cmd-click adds or removes one, Shift-click selects a range, Cmd-A selects all. An edit applies to everything selected. Hover an animation to preview it; Alt-click lays it over the others."),
            HelpItem(icon: symbolImage("circle.dotted"), title: "Auto and Custom", detail: "The size bar says AUTO when the app fitted the look and CUSTOM once you changed it. Custom animations have a teal dot, unsaved ones an orange dot. Reset to Auto (on the status line) fits them again, staged until Save."),
            HelpItem(icon: symbolImage("arrow.up.to.line"), title: "Gap above the head", detail: "Settings > Looks > Size and fit: how far under the bar's top the app keeps a buddy's head (0 to 12 pt, 1.5 by default). A smaller gap makes the buddy bigger. It only applies to buddies the app sized, never to a size you chose."),
            HelpItem(icon: symbolImage("arrow.down.to.line"), title: "Size bar readout", detail: "Under the size number: how much of the walking buddy hangs below the bar, as a share of its height. It turns orange when the head passes the top or the share is over your setting."),
            HelpItem(icon: symbolImage("ellipsis.circle"), title: "Re-sync all buddies", detail: "Settings > Looks has Re-sync all buddies: a choice to keep my edits or include them, with Stop and Undo re-sync after a run. The old Actions button is gone from the studio."),
            HelpItem(icon: symbolImage("arrow.triangle.2.circlepath"), title: "Re-sync", detail: "The button at the left end of the tool row refits this buddy and keeps animations you made Custom. Select several animations on purpose (Cmd-click, Shift-click, Cmd-A) and it refits exactly those, Custom included. Staged until Save, with Undo. While Re-sync all buddies runs it turns into a Stop square."),
            HelpItem(icon: symbolImage("arrow.left.and.right"), title: "One working width", detail: "Each Pokémon gets one working width worked out by Sync, so wide moves are never cut off at the sides."),
            HelpItem(icon: symbolImage("cursorarrow.click.2"), title: "Right-click for help", detail: "Right-click (or Ctrl-click) any studio control for a one-line explanation. On an animation tile the menu offers Edit sprite frames, Reset to Auto, Select only this and Help. Double-click a tile to reset it to Auto."),
            HelpItem(icon: symbolImage("arrow.uturn.backward.circle"), title: "Save, Revert and undo", detail: "⌘S saves, Revert throws the unsaved edits away, ⌘Z and Shift-⌘Z undo and redo staged edits. Closing with unsaved edits shows a bar: Save, Revert or Keep editing."),
            HelpItem(icon: symbolImage("rectangle.dashed"), title: "Window guide and onion skin", detail: "Top left of the stage: the window guide and the Walk faintly behind other animations. Undo and Redo sit at the right end of the tool row."),
            HelpItem(icon: symbolImage("film"), title: "Frame editor", detail: "Right-click an animation, then Edit sprite frames. Drag the picture to move it, drag a corner square to scale it, double-click to reset it. On the timeline click a frame, drag to reorder, and drag the start and stop brackets to choose what plays; Play or Space previews. Copy, Delete and Reset at the bottom right act on the selected frame (also in its right-click menu). Arrows step, Delete removes, Cmd-D copies. Back or Esc leaves; Save stores the edits."),
            HelpItem(icon: symbolImage("heart.text.square"), title: "Credits", detail: "The Pokémon art is SpriteCollab's (PMD Collab and its community artists, CC BY-NC 4.0), not ours: About, Settings > Credits, and right-click a Pokémon's name in the studio to see who drew it."),
            HelpItem(icon: symbolImage("play.circle"), title: "Replay the tour", detail: "The ? button beside Save (or the ? key), Actions > Show the tour, or Settings > Help > Replay editor tour. Skip or Esc ends it; it never changes your saved looks."),
            HelpItem(icon: symbolImage("sidebar.left"), title: "Where things moved", detail: "Fine-tune is gone: the overlap slider (Size and fit), the notch portal and Re-sync buddies now live on Looks. \"Keep animations in sync\" is one switch. More is called Settings."),
            HelpItem(icon: symbolImage("circle.lefthalf.filled"), title: "Turn the buddy", detail: "Drag the handle (the same thumb as the size bar) on the platform ring to turn the buddy; it stops at the directions the animation has art for. Clicking a dot or the ring does nothing. With the handle selected, Left / Right step through the directions."),
            HelpItem(icon: symbolImage("ruler"), title: "Brackets in the right margin", detail: "With the window guide on, they always show the gap above the head and how much of the buddy hangs below the bar, measured over the WORST picture of the animation (right-click the size bar to see which picture reaches highest), orange when it is outside your settings. The size bar's dot is green when the buddy fits the settings; CUSTOM resets to Auto when clicked."),
            HelpItem(icon: symbolImage("text.alignleft"), title: "Status line", detail: "One line under the tool row: the buddy's dialogue, results and messages. Hover it for the full text."),
        ]),
        HelpSection(title: "The Bubble tab", blurb: "Only bubble controls live here; nothing on this tab can change the buddy.", items: [
            HelpItem(icon: symbolImage("hand.draw"), title: "Move and resize", detail: "Drag the bubble, or pinch / scroll over it to resize. The Bubble size slider does the same; Flip mirrors it; Reset puts it back (Default / Custom shows which it is)."),
            HelpItem(icon: symbolImage("rectangle.stack"), title: "All animations", detail: "Red: an edit reaches the bubble of every animation of this buddy. Grey: only the animation shown behind the bubble. The plate at the top left names the animation, with an arrow on each side to pick which one; a dot means unsaved bubble edits."),
            HelpItem(icon: symbolImage("list.number"), title: "Priority", detail: "The button at the top right of the stage. Which reaction holds the bubble when several are active. Back returns here."),
        ]),
        HelpSection(title: "Claude Code", blurb: "The buddy follows what Claude Code is doing. This beats every other reaction.", items: [
            b(Bubble.claudeWorkAArt, "Orange spark", "Claude is working. Your buddy hurries along."),
            b(Bubble.claudeTool(.edit, 0), "Spark and pencil", "Claude is editing or writing a file (needs the Claude hooks)."),
            b(Bubble.claudeTool(.read, 0), "Spark and book", "Claude is reading a file."),
            b(Bubble.claudeTool(.search, 0), "Spark and magnifier", "Claude is searching your files (Grep, Glob)."),
            b(Bubble.claudeTool(.shell, 0), "Spark and terminal", "Claude is running a command."),
            b(Bubble.claudeTool(.web, 0), "Spark and globe", "Claude is on the web (search or fetch)."),
            b(Bubble.claudeAskArt, "Spark and “?”", "Claude is waiting for you (a permission or an answer). Your buddy stops and hops."),
            b(Bubble.claudeDoneArt, "Spark and green check", "Claude finished. Three happy hops, then back to normal."),
        ]),
        HelpSection(title: "Builds and tasks", blurb: "Needs the terminal hook (run Scripts/build-hooks.sh install). The letter shows the tool: X Xcode, S Swift, n npm, C Cargo, M make.", items: [
            b(Bubble.build(.swift, .workA), "Hammer with a badge", "A build or test is running in the terminal."),
            b(Bubble.build(.swift, .pass), "Badge and green check", "The build passed. Your buddy cheers."),
            b(Bubble.build(.swift, .fail), "Badge and red cross", "The build failed. Your buddy shakes its head."),
            b(Bubble.build(.test, .workA), "Teal T badge", "A test runner (pytest, jest, vitest, rspec...) is running."),
            HelpItem(icon: symbolImage("line.horizontal.3"), title: "Thin line under the buddy", detail: "A progress trail: a shimmer while something runs, a filling line when progress is known, flashing green or red at the end."),
        ]),
        HelpSection(title: "Git", blurb: "Needs the terminal hook (the same one as builds). Reported when the git command ends.", items: [
            b(Bubble.git(.rocket), "Rocket", "A push went through. Your buddy cheers."),
            b(Bubble.git(.force), "Rocket and red “!”", "A force push. Your buddy flinches."),
            b(Bubble.git(.download), "Download arrow", "A pull, fetch or clone finished."),
            b(Bubble.git(.merge), "Branches joining", "A merge, rebase, cherry-pick or revert went cleanly."),
            b(Bubble.git(.conflict), "Grey branches and red “!”", "A merge conflict. Your buddy shakes its head."),
            b(Bubble.named("check"), "Small green check", "A commit was made, or CI checks (gh run watch, gh pr checks) came back green."),
        ]),
        HelpSection(title: "Focus and music", blurb: "Things you start or play yourself.", items: [
            b(Bubble.focusAArt, "Hourglass", "A Focus timer is running. Your buddy walks steadily until it ends."),
            b(Bubble.noteSingleArt, "Music note", "Spotify or Music is playing. Your buddy dances. With album cover on, the cover shows in the bubble."),
        ]),
        HelpSection(title: "Quick feelings", blurb: "Short bubbles that pop up for a moment.", items: [
            b(Bubble.exclaimArt, "“!”", "Look here: you opened the panel, a calendar event is coming up, or it just woke up."),
            b(Bubble.questionArt, "“?”", "Curious: you opened an app it has not seen much, or it paused while wandering."),
            b(Bubble.dotsArt, "“…”", "Thinking while wandering, or the internet went away."),
            b(Bubble.heartArt, "Heart", "Happy: it was just released, you are back online, or a Focus session ended."),
            b(Bubble.boltArt, "Lightning bolt", "The charger was plugged in. Your buddy walks faster while charging."),
            b(Bubble.frownArt, "Sad face", "The battery is low (20% or less) on battery power. Your buddy slows down."),
            aw(.trophy, "Gold cup", "A trophy: you walked 100 m, 1 km, 10 km or a marathon, met 5, 10 or all buddies, kept a 7, 30 or 100 day streak, or caught Pokémon (the first, 10, 50, 151, a shiny, a whole type)."),
            aw(.bell, "Bell and check", "A command that ran for 2 minutes or more finished well (needs the terminal hook)."),
            aw(.contextLow, "Spark and gauge", "Claude Code's context window is about 80% full: time to wrap up or /compact. Needs the Claude hooks."),
            aw(.contextFull, "Spark and red gauge", "Claude's context is nearly full (92%+). The next long reply may get cut off or compacted."),
            b(Bubble.treasure(.berry), "Treasures", "Found while the Mac was locked: berry, leaf, acorn, flower, shell (common), feather, coin, mushroom, gem, star shard, pearl and fossil (rarer). Away 15 min: one find, 2 h: two, 8 h: three."),
            aw(.bellFail, "Bell and cross", "A command that ran for 2 minutes or more failed."),
            b(Bubble.named("check"), "Green check", "Something finished well."),
            b(Bubble.named("cross"), "Red cross", "Something failed."),
        ]),
        HelpSection(title: "Your Mac", blurb: "Switch these on or off under Reactions (Mac health and Plug & files).", items: [
            aw(.headphones, "Headphones and check", "Bluetooth headphones connected."),
            aw(.headphonesOff, "Headphones and cross", "Bluetooth headphones disconnected."),
            aw(.drive, "Drive and check", "An external drive was connected."),
            aw(.driveEject, "Plain drive", "A drive was ejected properly."),
            aw(.drivePulled, "Drive and red “!”", "A drive was pulled out without ejecting. It may need checking."),
            aw(.display, "Screen and check", "A display was connected."),
            aw(.displayOff, "Screen and cross", "A display was disconnected."),
            aw(.hot, "Thermometer and “!”", "Your Mac is critically hot. A red-orange glow shows earlier, when it is merely warm."),
            aw(.memory, "Chip and “!”", "Your Mac is critically short on memory."),
            aw(.lowPower, "Battery", "Low Power Mode switched on or off."),
            HelpItem(icon: symbolImage("bolt.fill"), title: "Bolt bubble and bolt on the ball", detail: "Stay awake is on: your Mac will not sleep, even with the lid closed. Click Stay awake at the bottom of the tray to turn it off. It also turns off when WindowWalker quits, at 20% battery and after the time limit you set (8 hours unless changed under Settings), and it is turned off at the next launch if WindowWalker closed unexpectedly while it was on. It needs a one-time OK; remove it under Settings."),
            aw(.batteryFull, "Battery and check", "Your battery just reached 100% on the charger."),
            aw(.diskLow, "Drive and red “!”", "Your startup disk has under 5 GB free."),
            aw(.downloaded, "Tray and check", "A download finished in your Downloads folder (switch on under Reactions)."),
            aw(.btLow, "Battery and red “!”", "A Bluetooth mouse, keyboard or AirPods dropped to 20% or less."),
            aw(.usbIn, "Plug and check", "A USB device was plugged in."),
            aw(.usbOut, "Plug and cross", "A USB device was unplugged."),
            aw(.airdrop, "Radar and check", "A file arrived by AirDrop (switch on under Reactions; it reads Downloads)."),
            aw(.recording, "Red dot", "A screen recorder (OBS, Loom, CleanShot, Kap, Camtasia, ScreenFlow) was opened."),
            aw(.camera, "Camera", "Your camera is in use. Meeting mode hides your buddy in its ball."),
        ]),
        HelpSection(title: "How your buddy looks", blurb: "No bubble, but you can see it.", items: [
            HelpItem(icon: symbolImage("thermometer.medium"), title: "Pulsing red-orange glow", detail: "Your Mac is running hot. Your buddy walks slower."),
            HelpItem(icon: symbolImage("memorychip"), title: "Slow grey-blue glow", detail: "Your Mac is short on memory. Your buddy walks a bit slower."),
            HelpItem(icon: symbolImage("hand.wave"), title: "Heart and cheer, first thing", detail: "Your first unlock of the day. After 7, 30 or 100 days in a row the bubble shows the number instead."),
            HelpItem(icon: symbolImage("zzz"), title: "Lying down with floating “z”", detail: "Sleeping, at night, when the screen is locked, or after “Nap now”."),
            HelpItem(icon: symbolImage("moon.zzz"), title: "“z”s drifting out of the notch", detail: "On a Mac with a notch your buddy sleeps inside it, out of sight, at bedtime (Bedtime & calendar → Sleep in the notch). It comes out of the same side in the morning."),
            HelpItem(icon: symbolImage("shadow"), title: "Soft shadow under the feet", detail: "It leans away from the sun: long in the morning and evening, short at noon, faint at night."),
            HelpItem(icon: symbolImage("shoeprints.fill"), title: "Tiny fading prints", detail: "Footprints left along the bar where your buddy walked. They fade after a few seconds."),
            HelpItem(icon: symbolImage("hand.tap"), title: "A tap on your trackpad", detail: "Felt only while a finger rests on it: one firm tap when Claude needs you, two light ones when it is done, a tap for a build result."),
            HelpItem(icon: symbolImage("circle.dotted"), title: "Glow and ring at the notch", detail: "Your buddy is jumping through the notch like a portal. Move or widen it under Buddy → Movement: a glowing blue notch shape shows where the portals are (a faint white one marks the real notch)."),
        ]),
    ]
}

private final class CardView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }
}

private final class HelpContent: NSView {
    override var isFlipped: Bool { true }
    private let headerHeight: CGFloat = 92
    private let margin: CGFloat = 20

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor, lines: Int = 0, width: CGFloat) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .systemFont(ofSize: size, weight: weight)
        t.textColor = color
        t.maximumNumberOfLines = lines
        t.preferredMaxLayoutWidth = width
        t.isSelectable = false
        let h = t.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height
        t.frame = NSRect(x: 0, y: 0, width: width, height: ceil(h))
        return t
    }

    private func build() {
        let w = bounds.width
        // Header
        let ball = NSImageView(image: pokeballIcon(side: 44))
        ball.frame = NSRect(x: margin, y: 24, width: 44, height: 44)
        addSubview(ball)
        let title = label("What everything means", size: 22, weight: .bold, width: w - margin * 2 - 60)
        title.frame.origin = NSPoint(x: margin + 58, y: 22)
        addSubview(title)
        let sub = label("Every icon and bubble your buddy can show.", size: 13, color: .secondaryLabelColor, width: w - margin * 2 - 60)
        sub.frame.origin = NSPoint(x: margin + 58, y: 52)
        addSubview(sub)
        let line = NSBox(frame: NSRect(x: 0, y: headerHeight - 1, width: w, height: 1))
        line.boxType = .separator
        addSubview(line)

        // Scrolling list
        let scroll = NSScrollView(frame: NSRect(x: 0, y: headerHeight, width: w, height: bounds.height - headerHeight))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let docW = w
        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: docW, height: 0))
        var y: CGFloat = 16
        let inner = docW - margin * 2
        let iconBox: CGFloat = 64, rowPad: CGFloat = 10
        let textX = rowPad + iconBox + 6
        let textW = inner - textX - rowPad
        for s in sections() {
            let h = label(s.title, size: 15, weight: .semibold, width: inner)
            h.frame.origin = NSPoint(x: margin, y: y)
            doc.addSubview(h)
            y += h.frame.height + 2
            let bl = label(s.blurb, size: 12, color: .secondaryLabelColor, width: inner)
            bl.frame.origin = NSPoint(x: margin, y: y)
            doc.addSubview(bl)
            y += bl.frame.height + 8

            // One rounded card holds the section's rows.
            var rows: [(NSTextField, NSTextField, HelpItem, CGFloat)] = []
            var total: CGFloat = 0
            for it in s.items {
                let t = label(it.title, size: 13, weight: .semibold, width: textW)
                let d = label(it.detail, size: 12, color: .secondaryLabelColor, width: textW)
                let rh = max(iconBox + 4, t.frame.height + d.frame.height + 2 + 20)
                rows.append((t, d, it, rh))
                total += rh
            }
            let card = CardView(frame: NSRect(x: margin, y: y, width: inner, height: total))
            var ry: CGFloat = 0
            for (i, r) in rows.enumerated() {
                let iv = NSImageView(image: r.2.icon)
                iv.imageScaling = .scaleNone
                iv.frame = NSRect(x: rowPad, y: ry + (r.3 - iconBox) / 2, width: iconBox, height: iconBox)
                card.addSubview(iv)
                let textH = r.0.frame.height + 2 + r.1.frame.height
                let ty = ry + (r.3 - textH) / 2
                r.0.frame.origin = NSPoint(x: textX, y: ty)
                r.1.frame.origin = NSPoint(x: textX, y: ty + r.0.frame.height + 2)
                card.addSubview(r.0)
                card.addSubview(r.1)
                if i > 0 {
                    let sep = NSBox(frame: NSRect(x: textX, y: ry, width: inner - textX - rowPad, height: 1))
                    sep.boxType = .separator
                    card.addSubview(sep)
                }
                ry += r.3
            }
            doc.addSubview(card)
            y += total + 22
        }
        doc.frame.size.height = y
        scroll.documentView = doc
        addSubview(scroll)
    }
}
