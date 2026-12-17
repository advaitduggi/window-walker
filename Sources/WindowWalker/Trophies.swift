import AppKit

/// Trophies: small milestones from numbers the app already keeps (distance walked, buddies met, days greeted in a row). Checked only
/// when one of those numbers changes (no timer). The first check after an update quietly files whatever you had already earned,
/// so only new milestones ever pop up (a cup bubble with a cheer).
struct TrophyFacts { var mm: Double, met: Int, total: Int, streak: Int; var caught = 0, shinyCaught = false, typeComplete = false }
struct Trophy { let id: String; let title: String; let earned: (TrophyFacts) -> Bool }

extension AppDelegate {
    static let trophyList: [Trophy] = [
        Trophy(id: "walk100m", title: "First 100 m") { $0.mm >= 100_000 },
        Trophy(id: "walk1km", title: "1 km walked") { $0.mm >= 1_000_000 },
        Trophy(id: "walk10km", title: "10 km walked") { $0.mm >= 10_000_000 },
        Trophy(id: "marathon", title: "A marathon") { $0.mm >= 42_195_000 },
        Trophy(id: "met5", title: "Met 5 buddies") { $0.met >= 5 },
        Trophy(id: "met10", title: "Met 10 buddies") { $0.met >= 10 },
        Trophy(id: "metAll", title: "Met every buddy (up to 50)") { $0.total >= 5 && $0.met >= min($0.total, 50) },
        Trophy(id: "streak7", title: "7 days in a row") { $0.streak >= 7 },
        Trophy(id: "streak30", title: "30 days in a row") { $0.streak >= 30 },
        Trophy(id: "streak100", title: "100 days in a row") { $0.streak >= 100 },
        Trophy(id: "catch1", title: "First catch") { $0.caught >= 1 },
        Trophy(id: "catch10", title: "10 species caught") { $0.caught >= 10 },
        Trophy(id: "catch50", title: "50 species caught") { $0.caught >= 50 },
        Trophy(id: "catch151", title: "151 species caught") { $0.caught >= 151 },
        Trophy(id: "catchShiny", title: "A shiny catch") { $0.shinyCaught },
        Trophy(id: "catchType", title: "Every Pokémon of a type") { $0.typeComplete },
    ]

    var trophiesEarned: Set<String> { Set(defaults.stringArray(forKey: "trophies") ?? []) }

    func checkTrophies() {
        let mm = defaults.double(forKey: "walkedMM")
        let seen = Set(defaults.stringArray(forKey: "seen") ?? [])
        let files = spriteFiles()
        let met = files.filter { seen.contains($0.path) }.count
        let streak = defaults.integer(forKey: "greetStreak")
        let first = defaults.object(forKey: "trophies") == nil   // nothing filed yet: file what you already have, silently
        var earned = trophiesEarned
        let records = dex.caught
        let facts = TrophyFacts(mm: mm, met: met, total: files.count, streak: streak, caught: records.count, shinyCaught: records.values.contains { $0.shiny }, typeComplete: defaults.bool(forKey: "dexTypeDone"))
        let fresh = Self.trophyList.filter { !earned.contains($0.id) && $0.earned(facts) }
        guard !fresh.isEmpty || first else { return }
        earned.formUnion(fresh.map(\.id))
        defaults.set(Array(earned).sorted(), forKey: "trophies")
        if !first, !fresh.isEmpty { balls.grant(.master) }   // a new trophy is worth a Master Ball (you keep at most one)
        guard !first, reactTrophies, enabled, let t = fresh.last else { return }
        trophyShown = t.title
        lastTrophyAt = Date()
        DispatchQueue.main.asyncAfter(owner: "Trophies.checkTrophies", deadline: .now() + 0.8) { [weak self] in   // let whatever just happened (a greeting) finish first
            self?.walker.verdict(Bubble.awareness(.trophy), ok: true, seconds: 4)
        }
    }

    /// "3 of 10 trophies" for the stats line.
    var trophyText: String { "\(trophiesEarned.intersection(Self.trophyList.map(\.id)).count) of \(Self.trophyList.count) trophies" }

    func setReactTrophies(_ on: Bool) { reactTrophies = on; defaults.set(on, forKey: "reactTrophies") }
}

/// Long commands: the zsh hook reports any command that ran for two minutes or more (`windowwalker://long/<ok|fail>?secs=N`), except
/// builds and git (which have their own reactions) and interactive programs, so you can look away and the buddy tells you it is done.
extension AppDelegate {
    func handleLong(_ ok: Bool, seconds: Double) {
        guard reactLong, enabled, seconds >= 30 else { return }
        walker.verdict(Bubble.awareness(ok ? .bell : .bellFail), ok: ok, seconds: 4)
        if !ok { raiseIssue("A long command failed", "It ran for \(Int(seconds / 60)) min before it failed", symbol: "terminal.fill") }
    }

    func setReactLong(_ on: Bool) { reactLong = on; defaults.set(on, forKey: "reactLong") }
}
