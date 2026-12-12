import AppKit

/// Everything that makes the buddy react arrives here as an Event. (S1: the reaction events only; environment, app and
/// integration state events join the funnel with the presence machine and the lanes.)
enum Event {
    case oneShot(_ art: BubbleArt?, delay: Double = 0, duration: Double = 1, tier: BubbleTier = .normal)   // a hop and a short bubble
    case mood(_ state: PackState, seconds: Double = 3)                                                      // cheer / sad / pain stop
    case music(Bool)
    case celebrate                                                                                          // end of a Focus
    case panelOpened                                                                                        // the "!" and the hop
}

extension Walker {
    /// Mints the cue for the event and runs the existing reaction. Main thread only.
    func handle(_ event: Event) {
        let cue = mintCue(for: event)
        #if SELFTEST
        WWLog.write("cue", "id=\(cue.id) kind=\(cue.kind.rawValue) tier=\(cue.tier)")
        #endif
        switch event {
        case let .oneShot(art, delay, duration, tier): emote(art, delay: delay, duration: duration, tier: tier)
        case let .mood(state, seconds): react(state, seconds: seconds)
        case let .music(on): setMusic(on)
        case .celebrate: celebrate()
        case .panelOpened: notice()
        }
    }

    private func mintCue(for event: Event) -> Cue {
        cueCounter += 1
        let now = CACurrentMediaTime()
        switch event {
        case let .oneShot(art, delay, duration, tier):
            return Cue(id: cueCounter, kind: .oneShot, owner: nil, tier: tier, expires: now + delay + 0.5, body: BodyRequest(kind: .additiveHop),
                       bubble: BubbleRequest(art: art, duration: duration, delay: delay), sound: nil, link: .independent, sync: .atStart)
        case let .mood(state, seconds):
            return Cue(id: cueCounter, kind: .mood, owner: nil, tier: .normal, expires: now + 1, body: BodyRequest(kind: .mood(state, hold: seconds)),
                       bubble: nil, sound: nil, link: .independent, sync: .atStart)
        case .music:
            return Cue(id: cueCounter, kind: .music, owner: "music", tier: .normal, expires: now + 1, body: nil, bubble: nil, sound: nil, link: .independent, sync: .atStart)
        case .celebrate:
            return Cue(id: cueCounter, kind: .celebrate, owner: nil, tier: .normal, expires: now + 1, body: nil, bubble: nil, sound: nil, link: .bodyLeads, sync: .afterEnd)
        case .panelOpened:
            return Cue(id: cueCounter, kind: .panelOpened, owner: nil, tier: .normal, expires: now + 0.5, body: BodyRequest(kind: .additiveHop),
                       bubble: BubbleRequest(art: Bubble.exclaimArt, duration: 1, delay: 0), sound: nil, link: .required, sync: .atStart)
        }
    }
}
