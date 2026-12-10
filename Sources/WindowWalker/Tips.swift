import Foundation

/// Every studio tooltip in one place, so the copy is reviewed together. Rules: `Name (shortcut): one short clause`, 60 characters at most, no full stop;
/// a disabled control says why in 40. Anything longer belongs in Help.swift. Accessibility labels are separate (full words).
enum Tips {
    static let save = "Save (Cmd-S): put changes on the menu bar buddy"
    static let saveClean = "Save (Cmd-S): nothing to save"
    static let revert = "Revert: drop unsaved changes"
    static let revertClean = "Revert: nothing to revert"
    static let undo = "Undo (Cmd-Z): last edit"
    static let redo = "Redo (Shift-Cmd-Z): the undone edit"
    static let nothingToUndo = "Nothing to undo"
    static let nothingToRedo = "Nothing to redo"
    static let stopResync = "Stop: finish this buddy, then stop"
    static func resyncSelected(_ n: Int) -> String { "Re-sync \(n) selected: refit them, custom included" }
    static let undoResync = "Undo re-sync: put the old looks back"
    static let resyncBuddy = "Re-sync: refit this buddy, keep custom looks"
    static let resyncAll = "Re-sync all: refit every buddy's auto looks"
    static let shiny = "Shiny: alternate colours"
    static let replayTour = "Replay the tour (?)"
    static let sync = "Re-sync: solve this buddy's looks again"
    static let editFrames = "Edit sprite frames: trim, copy, reorder"
    static let editFramesOff = "Nothing to edit: this animation has no picture"
    static let editPriority = "Edit priority (top right): who gets the bubble"
    static let play = "Play (Space): loop between the brackets"
    static let scaleChip = "Reset this frame's size and place"
    static let trimStart = "Start bracket: drag to where the loop begins"
    static let trimStop = "Stop bracket: drag to where the loop ends"
    static let dupFrame = "Copy frame (Cmd-D): duplicate this picture"
    static let delFrame = "Delete frame (Delete): remove this picture"
    static let resetFrame = "Reset frame: undo its size and place"
    static let undoFrame = "Undo (Cmd-Z): last frame edit"
    static let redoFrame = "Redo (Shift-Cmd-Z): the undone edit"
    static let resetPriority = "Reset order: back to the default"
    static let flip = "Flip: mirror the bubble"
    static let allAnimations = "All animations: red means every animation gets the bubble"
    static let bubblePlate = "The animation whose bubble you are editing"
    static let bubbleState = "Default or Custom: the bubble's own look"
    static let resetBubble = "Reset: put the bubble back"
    static let prevBuddy = "Previous Pokémon"
    static let nextBuddy = "Next Pokémon"
    static let prevAnimation = "Previous animation ([)"
    static let nextAnimation = "Next animation (])"
    static let prevFrame = "Previous frame"
    static let nextFrame = "Next frame"
    static let prevSymbol = "Previous symbol"
    static let nextSymbol = "Next symbol"
    static let backFrames = "Back: leave the frame editor"
    static let backPriority = "Back: leave the priority editor"
    static let windowGuide = "Window guide: show the menu bar box"
    static let tabBuddy = "Buddy: size, place, direction, speed"
    static let tabBubble = "Bubble: place, size, flip, symbol"
    static let tabReactions = "Reactions: pick the animation per event"
    static let speed = "Speed: how fast this plays"
    static let size = "Size: how big it is on the bar"
    static let height = "Height: how high it stands"
    static let move = "Move: drag animations into place"
    static let selectAll = "Select all (Cmd-A): edit every animation together"
    static let actions = "Actions: re-sync, copy, reset, undo"
    static let onion = "Onion skin: Walk faintly behind"
    static let resetToAuto = "Reset to Auto (double-click the buddy)"
    static let tileDirty = "Not saved yet"
    static let tileCustom = "Custom: changed by hand"
    static func editing(_ n: Int) -> String { "Editing \(n) animations (click for one)" }
    static func sizeReadout(_ pct: Int, _ gap: Double, _ height: Double) -> String { "Size: \(pct)% below the bar, \(String(format: "%.1f", gap)) pt from top, height \(String(format: "%+.1f", height))" }
    /// The picture that sets the gap and the one that sets the overlap (an animation with more than one picture).
    static func sizePeak(head: String, low: String, count: Int, pct: Int, gap: Double) -> String {
        head == low ? "Picture \(head) of \(count) binds: \(String(format: "%.1f", gap)) pt up, \(pct)% below" : "Head reaches the bar at picture \(head) of \(count)"
    }
    static let customSize = "Custom size: click to reset to Auto"
    static let dialRing = "Drag the handle to turn the buddy"
    static let gapAbove = "Gap above the head: smaller means bigger"
    static let sizeHeadOver = "Size: its head is above the bar"
    static func frameTile(_ t: String) -> String { "Frame \(t): click to pick, drag to move" }
    static func animationTile(_ t: String) -> String { "\(t): click to edit, Cmd-click for more" }
    static func fitMark(_ n: String) -> String { "\(n): adjusted to fit the bar" }

    /// Every fixed tip (for the self-test's length check).
    static var all: [String] {
        [save, saveClean, revert, revertClean, replayTour, undoResync, resyncBuddy, resyncAll, sync, editFrames, editFramesOff, editPriority, play, dupFrame, delFrame, resetFrame, undoFrame, redoFrame, resetPriority, undo, redo, nothingToUndo, nothingToRedo, stopResync, resyncSelected(12), flip, resetBubble,
         prevBuddy, nextBuddy, prevAnimation, nextAnimation, prevFrame, nextFrame, prevSymbol, nextSymbol, backFrames, backPriority, windowGuide, tabBuddy, tabBubble, tabReactions,
         speed, size, height, scaleChip, trimStart, trimStop, move, selectAll, actions, onion, resetToAuto, tileDirty, tileCustom, editing(12), sizeReadout(100, 12.5, 12.5), sizePeak(head: "12", low: "12", count: 12, pct: 100, gap: 12.5), customSize, dialRing, gapAbove, sizeHeadOver, allAnimations, bubblePlate, bubbleState,
         frameTile("12"), animationTile("Attack"), fitMark("At the lowest height")]
    }
}
