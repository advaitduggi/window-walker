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

// MARK: - Handlers behind Walker.handle
extension Walker {
    /// Menu opened: the sprite hops and a "!" badge pops up, the way a Pokémon notices you. Reuses the sprite as it is,
    /// so it works with any GIF (no extra art).
    func notice() {
        guard window.isVisible, !transitioning, !asleep, !napTransition, !reduceMotion else { return }   // one-shot: shows over Claude, Focus and music, which resume right after
        hop(6, duration: 0.3)
        puffBadge()
    }

    /// A one-shot reaction: a small hop and a speech bubble with `image` (heart, "?", "…") above the sprite.
    /// One-shot bubbles are brief, so they always show, whatever else is going on (Claude, Focus, music): the longer-lived
    /// bubble steps aside for the moment (`puffBadge`) and comes back.
    func emote(_ art: BubbleArt?, delay: Double = 0, duration: Double = 1, tier: BubbleTier = .normal) {
        guard window.isVisible, !asleep, !reduceMotion, delay > 0 || !transitioning else { return }   // a delayed one may start during a release
        guard admit(tier, delay: delay, duration: duration) else { return }   // a rejected bubble does not hop either
        if delay == 0 { hop(5, duration: 0.28) }
        announce(art?.tag, tier, after: delay)
        puffBadge(art, delay: delay, duration: duration)
    }

    /// Being petted: the pack's own "LookUp" (or "Nod") animation with a heart over it; buddies with neither get the usual hop and heart.
    func pet(heart: BubbleArt?) {
        guard window.isVisible, !asleep, !reduceMotion, !transitioning else { return }
        if gesture(["LookUp", "Nod"]) { puffBadge(heart, delay: 0.15, duration: 1.5) } else { emote(heart, duration: 1.5) }
    }
}
