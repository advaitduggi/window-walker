import Foundation

typealias CueID = Int

enum CueKind: String { case oneShot, mood, music, celebrate, panelOpened, song }

enum CueLink { case required, bodyLeads, independent }
enum CueSync { case atStart, atPeak, afterEnd, span }

struct BodyRequest {
    enum Kind { case gesture(String), additiveHop, mood(PackState, hold: Double) }
    var kind: Kind
}
struct BubbleRequest { var art: BubbleArt?; var duration: Double; var delay: Double }

/// One thing that should happen because of one event. S1 only mints and logs it; the bubble and body lanes (S2, S3) will own cues by id.
struct Cue {
    let id: CueID
    let kind: CueKind
    let owner: String?
    let tier: BubbleTier
    let expires: TimeInterval        // latest start; later means dropped, never played late
    var body: BodyRequest?
    var bubble: BubbleRequest?
    var sound: String?
    let link: CueLink
    let sync: CueSync
}
