import Foundation

/// One finger laid flat across several strings.
public struct Barre: Hashable, Codable, Sendable, Identifiable {
    public var id: String { "\(fret)-\(finger)-\(fromString)-\(toString)" }
    public let fret: Int
    public let finger: Int
    /// Lowest and highest string covered (string indexes, low = 0).
    public let fromString: Int
    public let toString: Int
}

/// One way to play a chord on the neck.
public struct Voicing: Hashable, Codable, Sendable, Identifiable {
    /// Fret per string, low string first. `nil` = muted, 0 = open.
    public let frets: [Int?]
    /// Finger per string (1 index ... 4 pinky). `nil` for open or muted strings.
    public let fingers: [Int?]
    public let barres: [Barre]
    /// Rough playing difficulty, 0 (easy) and up. About 0 to 10 in practice.
    public let difficulty: Double

    public var id: String { frets.map { $0.map(String.init) ?? "x" }.joined(separator: "-") }

    /// Lowest fretted fret, or 0 for all-open shapes.
    public var baseFret: Int { frets.compactMap { $0 }.filter { $0 > 0 }.min() ?? 0 }
    public var highestFret: Int { frets.compactMap { $0 }.max() ?? 0 }
    public var soundingStrings: [Int] { frets.indices.filter { frets[$0] != nil } }

    /// Readable shape with a space between strings, such as "x 4 6 6 5 4" or "x x 11 13 14 12".
    public var spacedShape: String {
        frets.map { $0.map(String.init) ?? "x" }.joined(separator: " ")
    }

    /// Compact shape such as "x32010" (frets above 9 are wrapped in parentheses).
    public var shape: String {
        frets.map { fret -> String in
            guard let fret else { return "x" }
            return fret > 9 ? "(\(fret))" : String(fret)
        }.joined()
    }

    public func midiNotes(in tuning: Tuning) -> [Int] {
        frets.enumerated().compactMap { string, fret in fret.map { tuning.midiNote(string: string, fret: $0) } }
    }

    public init(frets: [Int?], fingers: [Int?], barres: [Barre], difficulty: Double) {
        self.frets = frets
        self.fingers = fingers
        self.barres = barres
        self.difficulty = difficulty
    }
}

/// Finds every playable voicing of a chord on a given tuning.
public enum VoicingGenerator {
    public struct Options: Sendable {
        public var maxFret: Int = 15
        /// Largest distance between the lowest and highest fretted notes.
        public var maxSpan: Int = 4
        public var minStrings: Int = 3
        /// Require the chord's bass (its root, or the slash note) as the lowest note.
        public var rootInBass: Bool = true
        public var limit: Int = 24

        public init() {}
    }

    public static func voicings(for chord: Chord, tuning: Tuning, options: Options = Options()) -> [Voicing] {
        let chordPitches = chord.pitchClasses
        let required = chord.requiredPitchClasses
        let root = chord.bassPitch
        let strings = tuning.stringCount
        var seen = Set<[Int?]>()
        var found: [Voicing] = []

        var current = [Int?](repeating: nil, count: strings)

        func evaluate() {
            guard !seen.contains(current) else { return }
            seen.insert(current)
            guard let voicing = makeVoicing(frets: current, tuning: tuning, root: root, required: required, options: options) else { return }
            found.append(voicing)
        }

        for start in 1...max(1, options.maxFret - 1) {
            let window = start...min(start + options.maxSpan, options.maxFret)
            // Candidate frets per string inside this window (plus open and muted).
            let candidates: [[Int?]] = (0..<strings).map { string in
                var list: [Int?] = [nil]
                if chordPitches.contains(tuning.pitchClass(string: string, fret: 0)) { list.append(0) }
                for fret in window where chordPitches.contains(tuning.pitchClass(string: string, fret: fret)) {
                    list.append(fret)
                }
                return list
            }

            func search(_ string: Int) {
                if string == strings {
                    evaluate()
                    return
                }
                for option in candidates[string] {
                    current[string] = option
                    search(string + 1)
                }
                current[string] = nil
            }
            search(0)
        }

        let sorted = found.sorted {
            $0.difficulty != $1.difficulty ? $0.difficulty < $1.difficulty : $0.baseFret < $1.baseFret
        }

        // Drop voicings that are just a fuller voicing with some strings left out.
        var result: [Voicing] = []
        for candidate in sorted {
            let isPartial = result.contains { kept in
                candidate.soundingStrings.count < kept.soundingStrings.count &&
                    candidate.soundingStrings.allSatisfy { kept.frets[$0] == candidate.frets[$0] }
            }
            if !isPartial { result.append(candidate) }
            if result.count >= options.limit { break }
        }
        return result
    }

    static func makeVoicing(frets: [Int?], tuning: Tuning, root: PitchClass,
                            required: Set<PitchClass>, options: Options) -> Voicing? {
        let sounding = frets.indices.filter { frets[$0] != nil }
        guard sounding.count >= min(options.minStrings, tuning.stringCount) else { return nil }

        let lowest = sounding[0]
        if options.rootInBass, tuning.pitchClass(string: lowest, fret: frets[lowest]!) != root { return nil }

        var present = Set<PitchClass>()
        for string in sounding { present.insert(tuning.pitchClass(string: string, fret: frets[string]!)) }
        guard required.isSubset(of: present) else { return nil }

        // At most one muted string between sounding strings.
        let interiorMutes = (sounding.first!...sounding.last!).filter { frets[$0] == nil }.count
        guard interiorMutes <= 1 else { return nil }

        let fretted = sounding.compactMap { s -> (string: Int, fret: Int)? in
            let f = frets[s]!
            return f > 0 ? (s, f) : nil
        }
        let minFret = fretted.map(\.fret).min() ?? 0
        let maxFret = fretted.map(\.fret).max() ?? 0
        let span = fretted.isEmpty ? 0 : maxFret - minFret
        guard span <= options.maxSpan else { return nil }

        guard let fingering = Fingering.assign(frets: frets) else { return nil }

        // Difficulty score.
        var score = 0.0
        score += Double(fingering.fingerCount) * 0.75
        score += fingering.barres.contains { $0.finger == 1 && $0.toString - $0.fromString >= 3 } ? 1.1 : 0
        score += Double(fingering.barres.filter { $0.finger != 1 || $0.toString - $0.fromString < 3 }.count) * 0.5
        if span == 3 { score += 1.0 }
        if span >= 4 { score += 2.8 }
        if minFret > 0 { score += min(Double(minFret), 12) * 0.22 }
        score += Double(interiorMutes) * 1.4
        // Fuller voicings sound better and are what most players expect.
        switch sounding.count {
        case ...3: score += 1.5
        case 4: score += 0.8
        case 5: score += 0.2
        default: break
        }
        // Open strings make low shapes easier, but ringing next to high frets sounds and feels odd.
        let openStrings = sounding.filter { frets[$0] == 0 }.count
        if openStrings > 0 {
            if maxFret <= 3 {
                score -= 0.3 * Double(openStrings)          // classic open chords
            } else {
                score += 0.9 * Double(openStrings) + 0.35 * Double(max(0, maxFret - 4))
            }
        }
        // Bass-side muted strings are easy; treble-side mutes need deliberate damping.
        let trebleMutes = tuning.stringCount - 1 - sounding.last!
        score += Double(trebleMutes) * 0.8
        // The shapes players learn first: five or six strings in a row, rooted on one of the two lowest strings.
        let isFullShape = sounding.count >= tuning.stringCount - 1 && interiorMutes == 0 && trebleMutes == 0 && lowest <= 1
        if isFullShape { score -= 1.5 }

        return Voicing(frets: frets, fingers: fingering.fingers, barres: fingering.barres, difficulty: max(0, score))
    }
}

/// Works out a plausible fretting-hand fingering.
enum Fingering {
    struct Result {
        var fingers: [Int?]
        var barres: [Barre]
        var fingerCount: Int
    }

    static func assign(frets: [Int?]) -> Result? {
        var fingers = [Int?](repeating: nil, count: frets.count)
        let fretted = frets.indices.compactMap { s -> (string: Int, fret: Int)? in
            guard let f = frets[s], f > 0 else { return nil }
            return (s, f)
        }.sorted { $0.fret != $1.fret ? $0.fret < $1.fret : $0.string < $1.string }

        guard !fretted.isEmpty else { return Result(fingers: fingers, barres: [], fingerCount: 0) }
        let base = fretted[0].fret

        if fretted.count <= 4 {
            assignSequential(fretted, base: base, firstFinger: 1, into: &fingers)
            return Result(fingers: fingers, barres: [], fingerCount: fretted.count)
        }

        // Index-finger barre across the lowest fret.
        let atBase = fretted.filter { $0.fret == base }.map(\.string)
        let from = atBase.min()!, to = atBase.max()!
        var barres: [Barre] = []
        var rest = fretted.filter { $0.fret != base }
        if from < to {
            // Every string under the barre must be fretted at or above it.
            for s in from...to {
                guard let f = frets[s], f >= base else { return nil }
            }
            barres.append(Barre(fret: base, finger: 1, fromString: from, toString: to))
            for s in atBase { fingers[s] = 1 }
        } else {
            // A single note at the base fret: no barre, the index finger plays it.
            fingers[from] = 1
            rest = fretted.filter { $0.string != from }
        }

        if rest.count <= 3 {
            assignSequential(rest, base: base, firstFinger: 2, into: &fingers)
            return Result(fingers: fingers, barres: barres, fingerCount: 1 + rest.count)
        }

        // Group same-fret notes into partial barres for the other fingers.
        var groups: [(fret: Int, strings: [Int])] = []
        for fret in Set(rest.map(\.fret)).sorted() {
            let strings = rest.filter { $0.fret == fret }.map(\.string).sorted()
            guard let lo = strings.first, let hi = strings.last else { continue }
            let canBarre = (lo...hi).allSatisfy { s in (frets[s] ?? -1) >= fret }
            if canBarre {
                groups.append((fret, strings))
            } else {
                for s in strings { groups.append((fret, [s])) }
            }
        }
        guard groups.count <= 3 else { return nil }
        var finger = 1
        for (index, group) in groups.enumerated() {
            let remaining = groups.count - index - 1
            finger = max(finger + 1, min(group.fret - base + 1, 4 - remaining))
            for s in group.strings { fingers[s] = finger }
            if group.strings.count > 1 {
                barres.append(Barre(fret: group.fret, finger: finger, fromString: group.strings.first!, toString: group.strings.last!))
            }
        }
        return Result(fingers: fingers, barres: barres, fingerCount: 1 + groups.count)
    }

    private static func assignSequential(_ notes: [(string: Int, fret: Int)], base: Int, firstFinger: Int, into fingers: inout [Int?]) {
        var previous = firstFinger - 1
        for (index, note) in notes.enumerated() {
            let remaining = notes.count - index - 1
            let natural = min(note.fret - base + 1, 4 - remaining)
            let finger = max(previous + 1, natural)
            fingers[note.string] = finger
            previous = finger
        }
    }
}
