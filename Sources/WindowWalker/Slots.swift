import AppKit

// The bubble slot model and the body lease, as plain value types. Their stored properties live in Walker.swift (an extension cannot
// hold them); the rules that use them live in BubbleLane.swift (overlay slot, pending cues) and BodyLane.swift (the lease).

/// What the overlay slot is showing. At most ONE overlay exists at a time; a newer cue supersedes the older one (cancelling its id first).
enum OverlayKind: String { case badge, swap, songCover }
enum OverlayState: String { case popping, shown, swapped, leaving }

/// The short bubble ("!", heart, "?", battery bolt, song cover). With a base bubble up (Claude, build, Focus, music, pause) it borrows that
/// bubble's icon and gives it back (`swapped`); with none it is a bubble of its own (`shown`).
struct OverlaySlot {
    var cue: CueID
    var kind: OverlayKind
    var art: BubbleArt
    var until: CFTimeInterval
    var host: ObjectIdentifier?          // the base bubble layer whose icon is borrowed (rebuilds re-apply it to the new layer)
    var state: OverlayState
}

/// A short bubble that arrived while the buddy was being thrown out, swapped or recalled: it replays when that ends, unless it has expired.
struct PendingBubble {
    var cue: CueID
    var art: BubbleArt?
    var facing: CGFloat?
    var duration: Double
    var expires: CFTimeInterval
}

/// What the body is doing for a cue. Higher kinds win; additive hops (song, notice) never take the lease because they never swap art.
enum BodyKind: Int, Comparable {
    case noticeHop, moodHold, gesture
    static func < (a: BodyKind, b: BodyKind) -> Bool { a.rawValue < b.rawValue }
}
enum CueEnd: String { case finished, preempted, expired, dropped, cancelled }

struct BodyLease {
    var cue: CueID
    var kind: BodyKind
    var startedAt: CFTimeInterval
    var peakAt: CFTimeInterval
    var endsAt: CFTimeInterval
}
