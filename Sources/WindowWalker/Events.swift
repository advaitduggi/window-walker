import AppKit

/// Everything that makes the buddy react arrives here as an Event. (S1: the reaction events only; environment, app and
/// integration state events join the funnel with the presence machine and the lanes.)
enum Event {
    case oneShot(_ art: BubbleArt?, delay: Double = 0, duration: Double = 1, tier: BubbleTier = .normal, sync: CueSync = .atStart)   // a hop and a short bubble; `sync` times it to the body, `delay` is the fallback
    case mood(_ state: PackState, seconds: Double = 3)                                                      // cheer / sad / pain stop
    case music(Bool)
    case celebrate                                                                                          // end of a Focus
    case panelOpened                                                                                        // the "!" and the hop
    case songHop                                                                                            // a new song: one additive hop
    case songCover(_ art: BubbleArt?)                                                                       // its picture pops in the music bubble (same cue as the hop)
}

extension Walker {
    /// Mints the cue for the event and runs the existing reaction. Main thread only.
    /// A follow-up of an earlier cue (the song's cover arrives after its hop) passes that cue's id and keeps it.
    @discardableResult
    func handle(_ event: Event, cue reuse: CueID? = nil) -> CueID {
        var cue = mintCue(for: event, reuse: reuse)
        // Reduce Motion: the body half of a cue is dropped, the bubble stays.
        if reduceMotion, cue.body != nil { cue.body = nil }
        activeCue = cue.id; activeCueExpires = cue.expires
        defer { activeCue = 0 }
        if reuse == nil { Trace.note("cue", "id=\(cue.id) \(cue.kind.rawValue) tier=\(cue.tier) link=\(cue.link)") }
        #if SELFTEST
        if reuse == nil { WWLog.write("cue", "id=\(cue.id) kind=\(cue.kind.rawValue) tier=\(cue.tier) link=\(cue.link)") }
        #endif
        switch event {
        case let .oneShot(art, delay, duration, tier, sync): emote(art, delay: delay, at: sync == .atPeak ? .peak(fallback: delay) : sync == .afterEnd ? .end(fallback: delay) : nil, duration: duration, tier: tier)
        case let .mood(state, seconds): react(state, seconds: seconds)
        case let .music(on): setMusic(on)
        case .celebrate: celebrate()
        case .panelOpened: notice()
        case .songHop: songHop()
        case let .songCover(art): songCover(art)
        }
        return cue.id
    }

    private func mintCue(for event: Event, reuse: CueID?) -> Cue {
        if reuse == nil { cueCounter += 1 }
        let id = reuse ?? cueCounter
        let now = CACurrentMediaTime()
        switch event {
        case let .oneShot(art, delay, duration, tier, sync):
            return Cue(id: id, kind: .oneShot, owner: nil, tier: tier, expires: now + delay + 0.5, body: BodyRequest(kind: .additiveHop),
                       bubble: BubbleRequest(art: art, duration: duration, delay: delay), sound: nil, link: .independent, sync: sync)
        case let .mood(state, seconds):
            return Cue(id: id, kind: .mood, owner: nil, tier: .normal, expires: now + 1, body: BodyRequest(kind: .mood(state, hold: seconds)),
                       bubble: nil, sound: nil, link: .independent, sync: .atStart)
        case .music:
            return Cue(id: id, kind: .music, owner: "music", tier: .normal, expires: now + 1, body: nil, bubble: nil, sound: nil, link: .independent, sync: .atStart)
        case .celebrate:
            return Cue(id: id, kind: .celebrate, owner: nil, tier: .normal, expires: now + 1, body: nil, bubble: nil, sound: nil, link: .bodyLeads, sync: .afterEnd)
        case .panelOpened:
            return Cue(id: id, kind: .panelOpened, owner: nil, tier: .normal, expires: now + 0.5, body: BodyRequest(kind: .additiveHop),
                       bubble: BubbleRequest(art: Bubble.exclaimArt, duration: 1, delay: 0), sound: nil, link: .bodyLeads, sync: .atStart)
        case .songHop:
            return Cue(id: id, kind: .song, owner: "song", tier: .normal, expires: now + 0.5, body: BodyRequest(kind: .additiveHop), bubble: nil, sound: nil, link: .bodyLeads, sync: .atStart)
        case let .songCover(art):
            return Cue(id: id, kind: .song, owner: "song", tier: .normal, expires: now + 3, body: nil, bubble: BubbleRequest(art: art, duration: 2.5, delay: 0), sound: nil, link: .bodyLeads, sync: .atStart)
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
        // A pack's own Hop swaps the picture on the next turn (`gesture`'s zero-delay timer): the "!" is made just after it, as a beat of the same cue, so it
        // never pops on the old picture and then jumps to the new one's place. Without a gesture (a plain hop) it shows at once.
        if bodyLease?.kind == .gesture { playBeats(link: .bodyLeads, owner: "notice-bubble", [Beat(at: .offset(0.02), name: "bang") { [weak self] in self?.puffBadge() }]) }
        else { puffBadge() }
    }

    /// A one-shot reaction: a small hop and a speech bubble with `image` (heart, "?", "…") above the sprite.
    /// One-shot bubbles are brief, so they always show, whatever else is going on (Claude, Focus, music): the longer-lived
    /// bubble steps aside for the moment (`puffBadge`) and comes back.
    /// A bubble that has to wait (a fixed `delay`, or `at` the body's peak / end) is a beat of its cue's sheet: it is made when its time comes, and
    /// not at all if the body work was cancelled meanwhile (sleep, hide, a recall). `fromBeat` is that second call, at the moment itself.
    func emote(_ art: BubbleArt?, delay: Double = 0, at: Beat.At? = nil, duration: Double = 1, tier: BubbleTier = .normal, fromBeat: Bool = false) {
        let timed = !fromBeat && (at != nil || delay > 0)
        let wait = timed ? BeatPlan.delay(at ?? .offset(delay), now: CACurrentMediaTime(), lease: bodyLease) : 0
        guard window.isVisible, !asleep, !reduceMotion, wait > 0 || fromBeat || !transitioning else { return }   // a delayed one may start during a release
        guard admit(tier, delay: wait, duration: duration) else { return }   // a rejected bubble does not hop either
        if wait > 0, !fromBeat {
            playBeats(owner: "emote", [Beat(at: at ?? .offset(delay), name: "bubble") { [weak self] in self?.emote(art, duration: duration, tier: tier, fromBeat: true) }])
            return
        }
        if !fromBeat { hop(5, duration: 0.28) }
        announce(art?.tag, tier, after: 0)
        puffBadge(art, duration: duration)
    }

    /// Being petted: the pack's own "LookUp" (or "Nod") animation with a heart over it; buddies with neither get the usual hop and heart.
    func pet(heart: BubbleArt?) {
        guard window.isVisible, !asleep, !reduceMotion, !transitioning else { return }
        if gesture(["LookUp", "Nod"]) { playBeats(owner: "pet-heart", [Beat(at: .peak(fallback: 0.15), name: "heart") { [weak self] in self?.puffBadge(heart, duration: 1.5) }]) } else { emote(heart, duration: 1.5) }
    }
}
