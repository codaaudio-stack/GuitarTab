import Foundation

/// A key the music seems to be in.
public struct MusicalKey: Hashable, Sendable, CustomStringConvertible {
    public let tonic: PitchClass
    public let isMinor: Bool

    public init(tonic: PitchClass, isMinor: Bool) { self.tonic = tonic; self.isMinor = isMinor }

    /// Flat keys spell with flats (B♭, E♭ ...), sharp keys with sharps.
    public var style: AccidentalStyle {
        let major = isMinor ? tonic + 3 : tonic
        return [5, 10, 3, 8, 1, 6].contains(major.value) ? .flats : .sharps
    }

    /// Semitones of the scale degrees (natural minor for minor keys).
    public var steps: [Int] { isMinor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11] }
    public var scale: Set<PitchClass> { Set(steps.map { tonic + $0 }) }

    public var description: String { tonic.name(style).replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: "b", with: "♭") + (isMinor ? " minor" : " major") }
}

/// One suggested next chord, with why it works.
public struct ChordSuggestion: Hashable, Sendable, Identifiable {
    public let chord: Chord
    /// Roman numeral in the key, such as "IV", "V7/vi" or "♭VII".
    public let numeral: String
    /// A few words on what it does, such as "home chord" or "borrowed from C minor".
    public let reason: String
    public let advanced: Bool
    public var id: String { chord.id + numeral }
}

/// Suggests musical next chords from the chord just played and the ones before it: four
/// basic moves inside the key, and four advanced or unusual ones from outside it.
public enum Improviser {
    // MARK: Key

    /// Guesses the key from the chords so far, the most recent counting most.
    public static func guessKey(_ history: [Chord]) -> MusicalKey? {
        guard let last = history.last else { return nil }
        var best: (key: MusicalKey, score: Double)?
        for tonic in PitchClass.all {
            for minor in [false, true] {
                let key = MusicalKey(tonic: tonic, isMinor: minor)
                let scale = key.scale
                // Minor keys borrow the raised 7th for their V chord.
                let leading = minor ? Set(scale).union([tonic + 11]) : scale
                var score = 0.0
                for (i, chord) in history.suffix(8).enumerated() {
                    let weight = 0.6 + 0.4 * Double(i + 1) / Double(min(history.count, 8))
                    let tones = triadTones(chord)
                    if tones.isSubset(of: leading) { score += weight }
                    else if scale.contains(chord.root.pitchClass) { score += 0.3 * weight }
                    else { score -= 0.3 * weight }
                    // Chords on the tonic (and the dominant) make a key likelier.
                    if chord.root.pitchClass == tonic && isMinorish(chord) == minor { score += 0.5 * weight }
                    if chord.root.pitchClass == tonic + 7 && !isMinorish(chord) { score += 0.15 * weight }
                }
                // The first chord played is a strong hint of home.
                if history.first?.root.pitchClass == tonic && isMinorish(history.first!) == minor { score += 0.4 }
                // Prefer the plainer reading when tied: major over its relative minor.
                if minor { score -= 0.05 }
                if best == nil || score > best!.score { best = (key, score) }
            }
        }
        _ = last
        return best?.key
    }

    // MARK: Suggestions

    /// `count` basic and `count` advanced next chords after `chord` (5 and 5 by default).
    /// - Parameter variation: shifts which advanced ideas come up, so playing the same chord
    ///   again can offer different colors.
    public static func suggest(after chord: Chord, history: [Chord], variation: Int = 0, count: Int = 5) -> (key: MusicalKey, basic: [ChordSuggestion], advanced: [ChordSuggestion]) {
        let key = guessKey(history.isEmpty ? [chord] : history) ?? MusicalKey(tonic: chord.root.pitchClass, isMinor: isMinorish(chord))
        let style = key.style
        let degree = key.steps.firstIndex(of: chord.root.pitchClass.semitones(above: key.tonic)).map { $0 + 1 }
        // The chord just played and the one before it don't come straight back as ideas:
        // after G then Am, G can return only after one more chord.
        let recent = Array(history.suffix(2)) + [chord]
        func isRecent(_ c: Chord) -> Bool {
            recent.contains { $0.root.pitchClass == c.root.pitchClass && $0.type.id == c.type.id && $0.bassPitch == c.bassPitch }
        }

        // Basic: the usual next steps from this degree, in the key. The strongest move comes
        // first, as a plain triad; the rest are drawn in a changing order and now and then in
        // an easy richer form (its 7th, sus2, sus4 or add9), so the row isn't the same five
        // triads every time.
        var basic: [ChordSuggestion] = []
        var order: [(Int, String)] = []
        func want(_ deg: Int, _ reason: String) {
            if !order.contains(where: { $0.0 == deg }) { order.append((deg, reason)) }
        }
        if let degree {
            for (next, reason) in moves(from: degree, minor: key.isMinor) { want(next, reason) }
        } else if chord.type.id == "7" || chord.type.id == "9" || chord.type.id == "13" {
            // An outside dominant (a secondary dominant): resolve it a fourth up.
            let target = chord.root.pitchClass + 5
            if let d = key.steps.firstIndex(of: target.semitones(above: key.tonic)) { want(d + 1, "where this dominant wants to go") }
        }
        for (deg, reason) in fallbackOrder(minor: key.isMinor) { want(deg, reason) }
        for deg in 1...7 { want(deg, "in the key") }
        // A seed that changes with every move and with More ideas.
        let seed = variation &* 7 &+ history.count &* 3 &+ chord.root.pitchClass.semitones(above: PitchClass(0))
        if order.count > 2 {
            let head = order[0]
            var rest = Array(order.dropFirst())
            // Keep the closest few moves likely, but turn the order.
            let shift = seed % rest.count
            rest = Array(rest[shift...] + rest[..<shift])
            order = [head] + rest
        }
        func variant(_ deg: Int, slot: Int) -> (chord: Chord, numeral: String, note: String)? {
            guard let triad = diatonic(key, deg, seventh: false, style: style), triad.chord.type.id != "dim" else { return nil }
            let pick = slot == 0 ? 0 : (seed &+ slot &* 5) % 7
            let root = triad.chord.root.pitchClass
            func inKey(_ intervals: [Int]) -> Bool { intervals.allSatisfy { key.scale.contains(root + $0) } }
            switch pick {
            case 4:
                if let s = diatonic(key, deg, seventh: true, style: style) { return (s.chord, s.numeral, "with its 7th") }
            case 5:
                if inKey([2, 7]) { return (Chord(root: root, type: .named("sus2"), style: style), triad.numeral + "sus2", "open and airy") }
            case 6:
                if triad.chord.type.id == "maj" && inKey([2]) { return (Chord(root: root, type: .named("add9"), style: style), triad.numeral + "add9", "a little sparkle") }
                if inKey([5, 7]) { return (Chord(root: root, type: .named("sus4"), style: style), triad.numeral + "sus4", "suspended, wants to resolve") }
            default: break
            }
            return (triad.chord, triad.numeral, "")
        }
        for item in order where basic.count < count {
            let (deg, reason) = item
            guard let v = variant(deg, slot: basic.count) else { continue }
            if isRecent(v.chord) { continue }
            // Not the chord on screen in another dress (D, then Dmaj7): another degree instead.
            if v.chord.root.pitchClass == chord.root.pitchClass { continue }
            guard !basic.contains(where: { tooClose($0.chord, v.chord) || $0.chord.root.pitchClass == v.chord.root.pitchClass }) else { continue }
            basic.append(ChordSuggestion(chord: v.chord, numeral: v.numeral, reason: v.note.isEmpty ? reason : reason + ", " + v.note, advanced: false))
        }
        // Still short (the chords just played took places): plain triads, then sevenths.
        for seventh in [false, true] {
            for (deg, reason) in order where basic.count < count {
                guard let s = diatonic(key, deg, seventh: seventh, style: style), s.chord.type.id != "dim", !isRecent(s.chord),
                      s.chord.root.pitchClass != chord.root.pitchClass,
                      !basic.contains(where: { tooClose($0.chord, s.chord) || $0.chord.root.pitchClass == s.chord.root.pitchClass }) else { continue }
                basic.append(ChordSuggestion(chord: s.chord, numeral: s.numeral, reason: seventh ? "a richer version in the key" : reason, advanced: false))
            }
        }
        // Then suspended forms (a sus chord can't pass for the triad next to it).
        for (deg, reason) in order where basic.count < count {
            guard let t = diatonic(key, deg, seventh: false, style: style), t.chord.type.id != "dim" else { continue }
            let root = t.chord.root.pitchClass
            guard root != chord.root.pitchClass, !basic.contains(where: { $0.chord.root.pitchClass == root }) else { continue }
            for (type, intervals) in [("sus2", [2, 7]), ("sus4", [5, 7])] where intervals.allSatisfy({ key.scale.contains(root + $0) }) {
                let c = Chord(root: root, type: .named(type), style: style)
                guard !isRecent(c), !basic.contains(where: { tooClose($0.chord, c) }) else { continue }
                basic.append(ChordSuggestion(chord: c, numeral: t.numeral + type, reason: reason + ", suspended", advanced: false))
                break
            }
        }

        // Advanced: ideas from outside plain diatonic triads, picked for variety.
        let target = basic.first?.chord ?? Chord(root: key.tonic, type: .named(key.isMinor ? "m" : "maj"), style: style)
        var pool: [[ChordSuggestion]] = [
            // Secondary dominants aim at the basic ideas' plain triads (V7/V, not V7/Vadd9).
            secondaryDominants(key, targets: basic.compactMap { b in
                key.steps.firstIndex(of: b.chord.root.pitchClass.semitones(above: key.tonic)).flatMap { diatonic(key, $0 + 1, seventh: false, style: style)?.chord }
            }, style: style),
            borrowed(key, style: style),
            colors(basic, key: key, style: style),
            wildcards(key, chord: chord, target: target, style: style),
        ]
        var advanced: [ChordSuggestion] = []
        var round = 0
        while advanced.count < count && pool.contains(where: { !$0.isEmpty }) && round < 16 {
            for g in pool.indices where advanced.count < count && !pool[g].isEmpty {
                let i = (variation + round) % pool[g].count
                let s = pool[g].remove(at: i)
                let same = advanced.contains { $0.chord.root.pitchClass == s.chord.root.pitchClass && $0.chord.type == s.chord.type }
                let isPlayed = s.chord.root.pitchClass == chord.root.pitchClass && s.chord.type == chord.type
                let isBasic = basic.contains { tooClose($0.chord, s.chord) } || advanced.contains { tooClose($0.chord, s.chord) }
                if !same && !isPlayed && !isBasic && !isRecent(s.chord) { advanced.append(s) }
            }
            round += 1
        }
        return (key, basic, advanced)
    }

    /// Inversions: chords with their 3rd, 5th or 7th in the bass, picked so the bass moves
    /// smoothly from the chord just played (a step, or staying put), as in a walking bass line:
    /// C, then G/B, then Am. From the key's own chords, secondary dominants (D7/F♯ leading to G)
    /// and borrowed chords. Nothing too close to an idea already shown (no B/D♯ beside B),
    /// and not the chords just played.
    public static func inversions(after chord: Chord, history: [Chord], variation: Int = 0, count: Int = 5, excluding shown: [ChordSuggestion] = []) -> [ChordSuggestion] {
        let key = guessKey(history.isEmpty ? [chord] : history) ?? MusicalKey(tonic: chord.root.pitchClass, isMinor: isMinorish(chord))
        let style = key.style
        let recent = Array(history.suffix(2)) + [chord]
        func same(_ a: Chord, _ b: Chord) -> Bool { a.root.pitchClass == b.root.pitchClass && a.type.id == b.type.id }
        let from = chord.bassPitch
        // Chords to invert: (chord, numeral without figures, the 6/4 allowed, extra cost, suffix).
        var bases: [(chord: Chord, numeral: String, sixFour: Bool, cost: Double, of: String)] = []
        for degree in 1...7 {
            if let s = diatonic(key, degree, seventh: false, style: style) {
                bases.append((s.chord, s.numeral, [1, 4, 5].contains(degree), 0, ""))
            }
            if let s = diatonic(key, degree, seventh: true, style: style) {
                var n = s.numeral
                for suffix in ["maj7", "7"] where n.hasSuffix(suffix) { n = String(n.dropLast(suffix.count)); break }
                bases.append((s.chord, n, false, degree == 5 || degree == 2 ? 0.3 : 0.6, ""))
            }
        }
        let names = ["I", "ii", "iii", "IV", "V", "vi", "vii"]
        for target in 2...6 {
            let t = key.tonic + key.steps[target - 1]
            let of = "/" + (key.isMinor ? ["i", "ii", "III", "iv", "v", "VI", "VII"] : names)[target - 1]
            bases.append((Chord(root: t + 7, type: .named("7"), style: style), "V", false, 0.5, of))
            bases.append((Chord(root: t + 7, type: .named("maj"), style: style), "V", false, 0.6, of))
        }
        if !key.isMinor {
            // Borrowed from the minor key: spelled with flats (B♭/D, not A♯/C𝄪).
            bases.append((Chord(root: key.tonic + 5, type: .named("m"), style: .flats), "iv", false, 0.6, ""))
            bases.append((Chord(root: key.tonic + 10, type: .named("maj"), style: .flats), "♭VII", false, 0.7, ""))
            bases.append((Chord(root: key.tonic + 8, type: .named("maj"), style: .flats), "♭VI", false, 0.7, ""))
        }
        var scored: [(score: Double, idea: ChordSuggestion)] = []
        for b in bases {
            let tones = b.chord.type.intervals.map { b.chord.root.pitchClass + $0.semitones }
            let seventh = tones.count >= 4
            let figures = seventh ? ["6/5", "4/3", "4/2"] : ["6", "6/4"]
            for (i, figure) in figures.enumerated() where i + 1 < tones.count {
                if b.chord.type.id == "dim" && i > 0 { continue }
                if !seventh && i == 1 && !b.sixFour { continue }
                let bass = tones[i + 1]
                var idea = b.chord.withBass(bass, style: style)
                // No double sharps or flats: A♯/C𝄪 reads better as B♭/D.
                if idea.notes.contains(where: { ["##", "bb"].contains(where: $0.description.contains) }) {
                    let other: AccidentalStyle = style == .flats ? .sharps : .flats
                    idea = Chord(root: b.chord.root.pitchClass, type: b.chord.type, style: other).withBass(bass, style: other)
                }
                if recent.contains(where: { tooClose($0, idea) }) { continue }
                // The same chord or the same notes as an idea shown: never. Notes inside
                // another idea's: only if nothing better is left.
                if shown.contains(where: { same($0.chord, idea) || $0.chord.pitchClasses == idea.pitchClasses }) { continue }
                let crowded = shown.contains { tooClose($0.chord, idea) }
                let step = min(bass.semitones(above: from), from.semitones(above: bass))
                let name = (idea.bass ?? bass.spelled(style)).description.replacingOccurrences(of: "#", with: "♯")
                    .replacingOccurrences(of: "b", with: "♭")
                let move: String
                switch step {
                case 0: move = "the bass stays on \(name)"
                case 1, 2: move = "the bass steps \(bass.semitones(above: from) <= 2 ? "up" : "down") to \(name)"
                case 3, 4: move = "the bass moves a third to \(name)"
                default: move = "the bass leaps to \(name)"
                }
                var score = ([0: 1.0, 1: 0.0, 2: 0.2, 3: 1.2, 4: 1.4][step] ?? 2.5) + b.cost
                if i == 1 && !seventh { score += 0.6 }      // 6/4 chords are the spice
                if crowded { score += 10 }
                scored.append((score, ChordSuggestion(chord: idea, numeral: b.numeral + figure + b.of, reason: move, advanced: true)))
            }
        }
        scored.sort { $0.score < $1.score }
        // Variety: the best few, turned by More ideas, none too close to another.
        let pool = Array(scored.filter { $0.score < 10 }.prefix(max(count * 2, 8)))
        var picked: [(score: Double, idea: ChordSuggestion)] = []
        for k in 0..<pool.count where picked.count < count && !pool.isEmpty {
            let s = pool[(k + variation * 2) % pool.count]
            if !picked.contains(where: { tooClose($0.idea.chord, s.idea.chord) }) { picked.append(s) }
        }
        for s in scored where picked.count < count && !picked.contains(where: { tooClose($0.idea.chord, s.idea.chord) }) { picked.append(s) }
        return picked.sorted { $0.score < $1.score }.map(\.idea)
    }

    /// Two ideas too alike to show together, because one is easily heard as the other: the
    /// same chord with another bass (B and B/D♯), or one's notes inside the other's
    /// (B and B7/D♯, C and Am7/C, C and Cmaj9).
    public static func tooClose(_ a: Chord, _ b: Chord) -> Bool {
        if a.root.pitchClass == b.root.pitchClass && a.type.id == b.type.id { return true }
        let x = a.pitchClasses, y = b.pitchClasses
        return x.isSubset(of: y) || y.isSubset(of: x)
    }

    /// Common next degrees from each degree, with the reason, best first.
    static func moves(from degree: Int, minor: Bool) -> [(Int, String)] {
        if minor {
            switch degree {
            case 1: return [(6, "a warm lift"), (4, "a gentle step away"), (7, "up a whole step"), (5, "builds tension")]
            case 3: return [(6, "falls a third"), (7, "toward the relative major's V"), (4, "subdominant"), (1, "back home")]
            case 4: return [(5, "builds tension"), (1, "back home"), (7, "keeps it moving"), (6, "a softer step")]
            case 5: return [(1, "resolves home"), (6, "a deceptive turn"), (4, "falls back"), (3, "brightens")]
            case 6: return [(7, "climbs to the ♭VII"), (3, "the relative major"), (4, "drifts down"), (1, "home")]
            case 7: return [(3, "lands on the relative major"), (1, "home"), (6, "steps back"), (4, "subdominant")]
            default: return [(5, "builds tension"), (1, "home"), (4, "subdominant"), (6, "a warm lift")]
            }
        }
        switch degree {
        case 1: return [(4, "a gentle step away"), (5, "builds tension"), (6, "the relative minor"), (2, "starts a ii–V")]
        case 2: return [(5, "the classic ii–V"), (4, "softer move"), (1, "home"), (6, "a minor drift")]
        case 3: return [(6, "falls a fifth"), (4, "up a step"), (2, "toward the ii–V"), (1, "home")]
        case 4: return [(5, "builds tension"), (1, "plagal, back home"), (2, "a minor color"), (6, "the relative minor")]
        case 5: return [(1, "resolves home"), (6, "a deceptive turn"), (4, "falls back"), (2, "keeps it open")]
        case 6: return [(2, "falls a fifth"), (4, "rises to the IV"), (5, "builds tension"), (3, "steps down")]
        default: return [(1, "resolves home"), (3, "falls a fifth"), (6, "steps down"), (5, "dominant")]
        }
    }

    static func fallbackOrder(minor: Bool) -> [(Int, String)] {
        minor ? [(1, "home"), (4, "subdominant"), (6, "a warm lift"), (7, "up a whole step"), (3, "the relative major"), (5, "dominant")]
              : [(1, "home"), (4, "subdominant"), (5, "dominant"), (6, "the relative minor"), (2, "supertonic"), (3, "mediant")]
    }

    /// A diatonic chord on `degree` (1...7), with its numeral. In minor, V is major (harmonic minor).
    static func diatonic(_ key: MusicalKey, _ degree: Int, seventh: Bool, style: AccidentalStyle) -> (chord: Chord, numeral: String)? {
        guard (1...7).contains(degree) else { return nil }
        let steps = key.steps
        let root = key.tonic + steps[degree - 1]
        var third = (steps[(degree + 1) % 7] - steps[degree - 1] + 12) % 12
        var fifth = (steps[(degree + 3) % 7] - steps[degree - 1] + 12) % 12
        if key.isMinor && degree == 5 { third = 4; fifth = 7 }
        let type: String
        switch (third, fifth, seventh) {
        case (4, 7, false): type = "maj"
        case (3, 7, false): type = "m"
        case (3, 6, false): type = "dim"
        case (4, 7, true):
            let sev = key.isMinor && degree == 5 ? 10 : (steps[(degree + 5) % 7] - steps[degree - 1] + 12) % 12
            type = sev == 11 ? "maj7" : "7"
        case (3, 7, true): type = "m7"
        case (3, 6, true): type = "m7b5"
        default: type = "maj"
        }
        _ = fifth
        let chord = Chord(root: root, type: .named(type), style: style)
        return (chord, numeral(degree: degree, flat: false, quality: type))
    }

    static func numeral(degree: Int, flat: Bool, quality: String, of target: String? = nil) -> String {
        let base = ["I", "II", "III", "IV", "V", "VI", "VII"][(degree - 1) % 7]
        let minor = quality.hasPrefix("m") && !quality.hasPrefix("maj")
        var s = (flat ? "♭" : "") + (minor || quality == "dim" ? base.lowercased() : base)
        switch quality {
        case "dim": s += "°"
        case "m7b5": s += "ø7"
        case "maj", "m": break
        default: s += quality.hasPrefix("m") && !quality.hasPrefix("maj") ? String(quality.dropFirst()) : quality
        }
        if let target { s += "/" + target }
        return s
    }

    // MARK: Advanced groups

    /// V7 of a chord in the key: a dominant that pulls to it.
    static func secondaryDominants(_ key: MusicalKey, targets: [Chord], style: AccidentalStyle) -> [ChordSuggestion] {
        targets.compactMap { t in
            guard t.root.pitchClass != key.tonic, let d = key.steps.firstIndex(of: t.root.pitchClass.semitones(above: key.tonic)) else { return nil }
            let dom = Chord(root: t.root.pitchClass + 7, type: .named("7"), style: style)
            let tn = numeral(degree: d + 1, flat: false, quality: t.type.id)
            return ChordSuggestion(chord: dom, numeral: "V7/" + tn, reason: "pulls hard to \(t.prettySymbol)", advanced: true)
        }
    }

    /// Chords from the parallel key (modal interchange).
    static func borrowed(_ key: MusicalKey, style: AccidentalStyle) -> [ChordSuggestion] {
        let t = key.tonic
        let other = MusicalKey(tonic: t, isMinor: !key.isMinor).description
        if key.isMinor {
            return [
                ChordSuggestion(chord: Chord(root: t + 5, type: .named("maj"), style: style), numeral: "IV", reason: "Dorian lift, borrowed from \(other)", advanced: true),
                ChordSuggestion(chord: Chord(root: t + 1, type: .named("maj"), style: style), numeral: "♭II", reason: "Neapolitan, dark and dramatic", advanced: true),
                ChordSuggestion(chord: Chord(root: t, type: .named("maj"), style: style), numeral: "I", reason: "Picardy major, a bright ending", advanced: true),
                ChordSuggestion(chord: Chord(root: t + 2, type: .named("m7b5"), style: style), numeral: "iiø7", reason: "minor ii–V setup", advanced: true),
            ]
        }
        return [
            ChordSuggestion(chord: Chord(root: t + 5, type: .named("m"), style: style), numeral: "iv", reason: "borrowed, bittersweet", advanced: true),
            ChordSuggestion(chord: Chord(root: t + 10, type: .named("maj"), style: style), numeral: "♭VII", reason: "rock-style borrowed chord", advanced: true),
            ChordSuggestion(chord: Chord(root: t + 8, type: .named("maj"), style: style), numeral: "♭VI", reason: "epic, borrowed from \(other)", advanced: true),
            ChordSuggestion(chord: Chord(root: t + 3, type: .named("maj"), style: style), numeral: "♭III", reason: "borrowed, a bold shift", advanced: true),
        ]
    }

    /// The basic moves with richer chord colors.
    static func colors(_ basic: [ChordSuggestion], key: MusicalKey, style: AccidentalStyle) -> [ChordSuggestion] {
        basic.compactMap { s in
            let minor = isMinorish(s.chord)
            let deg = key.steps.firstIndex(of: s.chord.root.pitchClass.semitones(above: key.tonic)).map { $0 + 1 } ?? 1
            let dominant = !key.isMinor && deg == 5 || key.isMinor && deg == 5
            let type = minor ? (deg == 2 || deg == 4 ? "m9" : "m7") : (dominant ? "13" : (deg == 4 ? "maj7#11" : "maj9"))
            let chord = Chord(root: s.chord.root.pitchClass, type: .named(type), style: style)
            return ChordSuggestion(chord: chord, numeral: numeral(degree: deg, flat: false, quality: type),
                                   reason: "the \(s.chord.prettySymbol) move, richer color", advanced: true)
        }
    }

    /// Less common but strong moves.
    static func wildcards(_ key: MusicalKey, chord: Chord, target: Chord, style: AccidentalStyle) -> [ChordSuggestion] {
        let t = key.tonic, r = target.root.pitchClass
        var out = [
            ChordSuggestion(chord: Chord(root: r + 1, type: .named("7"), style: style), numeral: "subV7",
                            reason: "tritone sub, slides down into \(target.prettySymbol)", advanced: true),
            ChordSuggestion(chord: Chord(root: t + 7, type: .named("7sus4"), style: style), numeral: "V7sus4",
                            reason: "holds the tension before resolving", advanced: true),
            ChordSuggestion(chord: Chord(root: chord.root.pitchClass + 4, type: chord.type.tier == .basic ? chord.type : .named("maj"), style: style),
                            numeral: "mediant", reason: "chromatic mediant, a cinematic jump", advanced: true),
        ]
        if !key.isMinor {
            out.append(ChordSuggestion(chord: Chord(root: t + 10, type: .named("7"), style: style), numeral: "♭VII7",
                                       reason: "backdoor dominant, resolves softly home", advanced: true))
            out.append(ChordSuggestion(chord: Chord(root: chord.root.pitchClass + 1, type: .named("dim7"), style: style), numeral: "passing °7",
                                       reason: "passing diminished, climbs a half step", advanced: true))
        } else {
            out.append(ChordSuggestion(chord: Chord(root: t + 11, type: .named("dim7"), style: style), numeral: "vii°7",
                                       reason: "leading-tone diminished, pulls home", advanced: true))
        }
        return out
    }

    // MARK: Helpers

    static func isMinorish(_ chord: Chord) -> Bool {
        chord.type.intervals.contains { $0.semitones == 3 } && !chord.type.intervals.contains { $0.semitones == 4 }
    }

    /// Root, third and fifth (the parts that decide the key).
    static func triadTones(_ chord: Chord) -> Set<PitchClass> {
        Set(chord.type.intervals.filter { [0, 3, 4, 6, 7, 8].contains($0.semitones % 12) && $0.semitones < 12 }
            .map { chord.root.pitchClass + $0.semitones })
    }
}
