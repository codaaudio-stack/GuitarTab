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
        let playedPCs = Set([chord.root.pitchClass])
        // The chord just played and the one before it don't come straight back as ideas:
        // after G then Am, G can return only after one more chord.
        let recent = Array(history.suffix(2)) + [chord]
        func isRecent(_ c: Chord) -> Bool {
            recent.contains { $0.root.pitchClass == c.root.pitchClass && $0.type.id == c.type.id && $0.bassPitch == c.bassPitch }
        }

        // Basic: the usual next steps from this degree, as plain triads in the key.
        var basic: [ChordSuggestion] = []
        func addBasic(_ deg: Int, _ reason: String) {
            guard basic.count < count, let s = diatonic(key, deg, seventh: false, style: style), s.chord.type.id != "dim" else { return }
            guard !playedPCs.contains(s.chord.root.pitchClass) || s.chord.type != chord.type else { return }
            guard !isRecent(s.chord) else { return }
            guard !basic.contains(where: { $0.chord.root.pitchClass == s.chord.root.pitchClass }) else { return }
            basic.append(ChordSuggestion(chord: s.chord, numeral: s.numeral, reason: reason, advanced: false))
        }
        if let degree {
            for (next, reason) in moves(from: degree, minor: key.isMinor) { addBasic(next, reason) }
        } else if chord.type.id == "7" || chord.type.id == "9" || chord.type.id == "13" {
            // An outside dominant (a secondary dominant): resolve it a fourth up.
            let target = chord.root.pitchClass + 5
            if let d = key.steps.firstIndex(of: target.semitones(above: key.tonic)) { addBasic(d + 1, "where this dominant wants to go") }
        }
        for (deg, reason) in fallbackOrder(minor: key.isMinor) { addBasic(deg, reason) }
        // Short of plain triads (two were just played): richer versions of the key's chords.
        for deg in [2, 4, 6, 1, 5, 3] where basic.count < count {
            guard let s = diatonic(key, deg, seventh: true, style: style), !isRecent(s.chord),
                  !basic.contains(where: { $0.chord.root.pitchClass == s.chord.root.pitchClass && $0.chord.type == s.chord.type }) else { continue }
            basic.append(ChordSuggestion(chord: s.chord, numeral: s.numeral, reason: "a richer version in the key", advanced: false))
        }

        // Advanced: ideas from outside plain diatonic triads, picked for variety.
        let target = basic.first?.chord ?? Chord(root: key.tonic, type: .named(key.isMinor ? "m" : "maj"), style: style)
        var pool: [[ChordSuggestion]] = [
            secondaryDominants(key, targets: basic.map(\.chord), style: style),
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
                let isBasic = basic.contains { $0.chord.root.pitchClass == s.chord.root.pitchClass && $0.chord.type == s.chord.type }
                if !same && !isPlayed && !isBasic && !isRecent(s.chord) { advanced.append(s) }
            }
            round += 1
        }
        return (key, basic, advanced)
    }

    /// Inversions: chords of the key with their 3rd, 5th or 7th in the bass, picked so the
    /// bass moves smoothly from the chord just played (a step, or staying put), as in a
    /// walking bass line: C, then G/B, then Am. Ideas already shown as basic or advanced, and
    /// the chords just played, are left out.
    public static func inversions(after chord: Chord, history: [Chord], variation: Int = 0, count: Int = 5, excluding shown: [ChordSuggestion] = []) -> [ChordSuggestion] {
        let key = guessKey(history.isEmpty ? [chord] : history) ?? MusicalKey(tonic: chord.root.pitchClass, isMinor: isMinorish(chord))
        let style = key.style
        let recent = Array(history.suffix(2)) + [chord]
        func same(_ a: Chord, _ b: Chord) -> Bool {
            a.root.pitchClass == b.root.pitchClass && a.type.id == b.type.id && a.bassPitch == b.bassPitch
        }
        let from = chord.bassPitch
        var scored: [(score: Double, idea: ChordSuggestion)] = []
        for degree in 1...7 {
            for seventh in [false, true] {
                // Sevenths in inversion: the dominant and the ii (V6/5, V4/3, V4/2, ii6/5).
                if seventh && !(degree == 5 || degree == 2) { continue }
                guard let s = diatonic(key, degree, seventh: seventh, style: style) else { continue }
                let tones = s.chord.type.intervals.map { s.chord.root.pitchClass + $0.semitones }
                let figures = seventh ? ["6/5", "4/3", "4/2"] : ["6", "6/4"]
                for (i, figure) in figures.enumerated() where i + 1 < tones.count {
                    let bass = tones[i + 1]
                    // The diminished triad only in first inversion (vii°6); second inversion
                    // only on I, IV and V, where it's common (cadential, pedal and passing 6/4).
                    if s.chord.type.id == "dim" && i > 0 { continue }
                    if !seventh && i == 1 && ![1, 4, 5].contains(degree) { continue }
                    let idea = s.chord.withBass(bass, style: style)
                    if recent.contains(where: { same($0, idea) }) || shown.contains(where: { same($0.chord, idea) }) { continue }
                    let step = min(bass.semitones(above: from), from.semitones(above: bass))
                    let name = bass.spelled(style).description.replacingOccurrences(of: "#", with: "♯")
                        .replacingOccurrences(of: "b", with: "♭")
                    let move: String
                    switch step {
                    case 0: move = "the bass stays on \(name)"
                    case 1, 2: move = "the bass steps \(bass.semitones(above: from) <= 2 ? "up" : "down") to \(name)"
                    case 3, 4: move = "the bass moves a third to \(name)"
                    default: move = "the bass leaps to \(name)"
                    }
                    let base = s.numeral.hasSuffix("7") ? String(s.numeral.dropLast()) : s.numeral
                    var score = [0: 1.0, 1: 0.0, 2: 0.2, 3: 1.2, 4: 1.4][step] ?? 2.5
                    if i == 1 && !seventh { score += 0.6 }      // 6/4 chords are the spice
                    if seventh { score += 0.3 }
                    scored.append((score, ChordSuggestion(chord: idea, numeral: base + figure, reason: move, advanced: true)))
                }
            }
        }
        scored.sort { $0.score < $1.score }
        // Variety: the best few, turned by More ideas, one per chord.
        let pool = Array(scored.prefix(max(count * 2, 8)))
        var picked: [ChordSuggestion] = []
        for k in 0..<pool.count where picked.count < count {
            let s = pool[(k + variation * 2) % pool.count].idea
            if !picked.contains(where: { $0.chord.root.pitchClass == s.chord.root.pitchClass && $0.chord.type.id == s.chord.type.id }) { picked.append(s) }
        }
        for s in scored.map(\.idea) where picked.count < count && !picked.contains(where: { same($0.chord, s.chord) }) { picked.append(s) }
        return picked.sorted { a, b in
            (scored.first { same($0.idea.chord, a.chord) }?.score ?? 0) < (scored.first { same($0.idea.chord, b.chord) }?.score ?? 0)
        }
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
            ChordSuggestion(chord: Chord(root: t + 5, type: .named("m"), style: style), numeral: "iv", reason: "borrowed from \(other), bittersweet", advanced: true),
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
