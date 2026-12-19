import Foundation

/// How common or unusual a chord type is. Drives the Basic ↔ Advanced mix.
public enum ChordTier: Int, Codable, CaseIterable, Comparable, Sendable {
    case basic = 1, intermediate, advanced, exotic

    public var label: String {
        switch self {
        case .basic: return "Basic"
        case .intermediate: return "Intermediate"
        case .advanced: return "Advanced"
        case .exotic: return "Exotic"
        }
    }

    public static func < (lhs: ChordTier, rhs: ChordTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum ChordCategory: String, Codable, CaseIterable, Sendable {
    case triad = "Triads"
    case power = "Power"
    case suspended = "Suspended"
    case sixth = "Sixths"
    case seventh = "Sevenths"
    case added = "Added tones"
    case ninth = "Ninths"
    case eleventh = "Elevenths"
    case thirteenth = "Thirteenths"
    case altered = "Altered"
}

/// A chord quality such as "m7b5": a formula of intervals above the root.
public struct ChordType: Identifiable, Hashable, Codable, Sendable {
    /// Stable id, also the main symbol ("" is written as "maj").
    public let id: String
    public let name: String
    /// The primary symbol first, then alternatives.
    public let symbols: [String]
    public let intervals: [Interval]
    /// Degrees a voicing may leave out (for example the 5th of a 9th chord).
    public let optionalDegrees: Set<Int>
    public let tier: ChordTier
    public let category: ChordCategory
    /// Shown in the "Popular" list of the chord browser.
    public let isPopular: Bool

    public var symbol: String { symbols.first ?? "" }

    public var formula: String { intervals.map(\.description).joined(separator: "-") }

    public var requiredIntervals: [Interval] {
        intervals.filter { !optionalDegrees.contains($0.degree) || $0.degree == 1 }
    }

    init(_ id: String, _ name: String, symbols: [String], _ formula: String,
         optional: Set<Int> = [], tier: ChordTier, _ category: ChordCategory, popular: Bool = false) {
        self.id = id
        self.name = name
        self.symbols = symbols
        self.intervals = Interval.formula(formula)
        self.optionalDegrees = optional
        self.tier = tier
        self.category = category
        self.isPopular = popular
    }
}

public extension ChordType {
    /// Every chord type the app knows, from everyday triads to rare altered chords.
    static let all: [ChordType] = [
        // Triads
        ChordType("maj", "Major", symbols: ["", "maj", "M"], "1 3 5", tier: .basic, .triad, popular: true),
        ChordType("m", "Minor", symbols: ["m", "min", "-"], "1 b3 5", tier: .basic, .triad, popular: true),
        ChordType("dim", "Diminished", symbols: ["dim", "°"], "1 b3 b5", tier: .intermediate, .triad, popular: true),
        ChordType("aug", "Augmented", symbols: ["aug", "+"], "1 3 #5", tier: .intermediate, .triad),
        ChordType("b5", "Major flat five", symbols: ["(b5)", "-5"], "1 3 b5", tier: .exotic, .triad),
        // Power
        ChordType("5", "Power chord", symbols: ["5"], "1 5", tier: .basic, .power, popular: true),
        // Suspended
        ChordType("sus2", "Suspended 2nd", symbols: ["sus2"], "1 2 5", tier: .basic, .suspended, popular: true),
        ChordType("sus4", "Suspended 4th", symbols: ["sus4", "sus"], "1 4 5", tier: .basic, .suspended, popular: true),
        ChordType("sus24", "Suspended 2nd and 4th", symbols: ["sus2sus4", "sus24"], "1 2 4 5", optional: [5], tier: .advanced, .suspended),
        ChordType("7sus4", "Dominant 7th suspended 4th", symbols: ["7sus4", "7sus"], "1 4 5 b7", optional: [5], tier: .intermediate, .suspended, popular: true),
        ChordType("7sus2", "Dominant 7th suspended 2nd", symbols: ["7sus2"], "1 2 5 b7", optional: [5], tier: .advanced, .suspended),
        ChordType("maj7sus2", "Major 7th suspended 2nd", symbols: ["maj7sus2"], "1 2 5 7", optional: [5], tier: .exotic, .suspended),
        ChordType("6sus4", "6th suspended 4th", symbols: ["6sus4"], "1 4 5 6", optional: [5], tier: .exotic, .suspended),
        // Sixths
        ChordType("6", "Major 6th", symbols: ["6", "maj6"], "1 3 5 6", optional: [5], tier: .intermediate, .sixth),
        ChordType("m6", "Minor 6th", symbols: ["m6", "min6"], "1 b3 5 6", optional: [5], tier: .intermediate, .sixth),
        ChordType("69", "6/9", symbols: ["6/9", "69"], "1 3 5 6 9", optional: [5], tier: .advanced, .sixth),
        ChordType("m69", "Minor 6/9", symbols: ["m6/9", "m69"], "1 b3 5 6 9", optional: [5], tier: .advanced, .sixth),
        // Sevenths
        ChordType("7", "Dominant 7th", symbols: ["7", "dom7"], "1 3 5 b7", optional: [5], tier: .basic, .seventh, popular: true),
        ChordType("maj7", "Major 7th", symbols: ["maj7", "M7", "Δ7"], "1 3 5 7", optional: [5], tier: .basic, .seventh, popular: true),
        ChordType("m7", "Minor 7th", symbols: ["m7", "min7", "-7"], "1 b3 5 b7", optional: [5], tier: .basic, .seventh, popular: true),
        ChordType("mMaj7", "Minor major 7th", symbols: ["m(maj7)", "mM7", "-Δ7"], "1 b3 5 7", optional: [5], tier: .advanced, .seventh),
        ChordType("m7b5", "Half-diminished", symbols: ["m7b5", "ø7"], "1 b3 b5 b7", tier: .intermediate, .seventh, popular: true),
        ChordType("dim7", "Diminished 7th", symbols: ["dim7", "°7"], "1 b3 b5 bb7", tier: .intermediate, .seventh, popular: true),
        ChordType("aug7", "Augmented 7th", symbols: ["7#5", "aug7", "+7"], "1 3 #5 b7", tier: .advanced, .seventh),
        ChordType("maj7#5", "Augmented major 7th", symbols: ["maj7#5", "+M7"], "1 3 #5 7", tier: .advanced, .seventh),
        ChordType("7b5", "Dominant 7th flat five", symbols: ["7b5"], "1 3 b5 b7", tier: .advanced, .seventh),
        ChordType("maj7b5", "Major 7th flat five", symbols: ["maj7b5"], "1 3 b5 7", tier: .exotic, .seventh),
        ChordType("dimMaj7", "Diminished major 7th", symbols: ["dim(maj7)", "°M7"], "1 b3 b5 7", tier: .exotic, .seventh),
        // Added tones
        ChordType("add9", "Added 9th", symbols: ["add9", "add2"], "1 3 5 9", optional: [5], tier: .intermediate, .added, popular: true),
        ChordType("madd9", "Minor added 9th", symbols: ["madd9", "m(add9)"], "1 b3 5 9", optional: [5], tier: .intermediate, .added),
        ChordType("add11", "Added 11th", symbols: ["add11", "add4"], "1 3 5 11", optional: [5], tier: .advanced, .added),
        ChordType("madd11", "Minor added 11th", symbols: ["madd11", "m(add4)"], "1 b3 5 11", optional: [5], tier: .advanced, .added),
        ChordType("addSharp11", "Added sharp 11th", symbols: ["add#11", "(#11)"], "1 3 5 #11", optional: [5], tier: .exotic, .added),
        // Ninths
        ChordType("9", "Dominant 9th", symbols: ["9"], "1 3 5 b7 9", optional: [5], tier: .intermediate, .ninth, popular: true),
        ChordType("maj9", "Major 9th", symbols: ["maj9", "M9", "Δ9"], "1 3 5 7 9", optional: [5], tier: .intermediate, .ninth),
        ChordType("m9", "Minor 9th", symbols: ["m9", "min9", "-9"], "1 b3 5 b7 9", optional: [5], tier: .intermediate, .ninth),
        ChordType("mMaj9", "Minor major 9th", symbols: ["m(maj9)", "mM9"], "1 b3 5 7 9", optional: [5], tier: .exotic, .ninth),
        ChordType("9sus4", "Dominant 9th suspended 4th", symbols: ["9sus4", "9sus"], "1 4 5 b7 9", optional: [5], tier: .advanced, .ninth),
        ChordType("m7b9", "Minor 7th flat 9th", symbols: ["m7b9"], "1 b3 5 b7 b9", optional: [5], tier: .exotic, .ninth),
        ChordType("m9b5", "Half-diminished 9th", symbols: ["m9b5", "ø9"], "1 b3 b5 b7 9", tier: .exotic, .ninth),
        ChordType("maj9#11", "Major 9th sharp 11th", symbols: ["maj9#11"], "1 3 5 7 9 #11", optional: [5, 9], tier: .exotic, .ninth),
        // Elevenths
        ChordType("11", "Dominant 11th", symbols: ["11"], "1 3 5 b7 9 11", optional: [3, 5, 9], tier: .advanced, .eleventh),
        ChordType("m11", "Minor 11th", symbols: ["m11", "min11", "-11"], "1 b3 5 b7 9 11", optional: [5, 9], tier: .advanced, .eleventh),
        ChordType("maj11", "Major 11th", symbols: ["maj11", "M11"], "1 3 5 7 9 11", optional: [5, 9], tier: .exotic, .eleventh),
        ChordType("7#11", "Dominant 7th sharp 11th", symbols: ["7#11", "7(#11)"], "1 3 5 b7 #11", optional: [5], tier: .advanced, .eleventh),
        ChordType("maj7#11", "Major 7th sharp 11th (Lydian)", symbols: ["maj7#11", "Δ7#11"], "1 3 5 7 #11", optional: [5], tier: .advanced, .eleventh),
        ChordType("9#11", "Dominant 9th sharp 11th", symbols: ["9#11"], "1 3 5 b7 9 #11", optional: [5, 9], tier: .exotic, .eleventh),
        ChordType("m7add11", "Minor 7th added 11th", symbols: ["m7add11", "m7(11)"], "1 b3 5 b7 11", optional: [5], tier: .advanced, .eleventh),
        // Thirteenths
        ChordType("13", "Dominant 13th", symbols: ["13"], "1 3 5 b7 9 13", optional: [5, 9], tier: .advanced, .thirteenth),
        ChordType("maj13", "Major 13th", symbols: ["maj13", "M13", "Δ13"], "1 3 5 7 9 13", optional: [5, 9], tier: .advanced, .thirteenth),
        ChordType("m13", "Minor 13th", symbols: ["m13", "min13", "-13"], "1 b3 5 b7 9 13", optional: [5, 9], tier: .advanced, .thirteenth),
        ChordType("13sus4", "Dominant 13th suspended 4th", symbols: ["13sus4", "13sus"], "1 4 5 b7 9 13", optional: [5, 9], tier: .exotic, .thirteenth),
        ChordType("13#11", "Dominant 13th sharp 11th", symbols: ["13#11"], "1 3 5 b7 9 #11 13", optional: [5, 9], tier: .exotic, .thirteenth),
        ChordType("13b9", "Dominant 13th flat 9th", symbols: ["13b9"], "1 3 5 b7 b9 13", optional: [5], tier: .exotic, .thirteenth),
        ChordType("13#9", "Dominant 13th sharp 9th", symbols: ["13#9"], "1 3 5 b7 #9 13", optional: [5], tier: .exotic, .thirteenth),
        // Altered dominants
        ChordType("7b9", "Dominant 7th flat 9th", symbols: ["7b9"], "1 3 5 b7 b9", optional: [5], tier: .advanced, .altered),
        ChordType("7#9", "Dominant 7th sharp 9th", symbols: ["7#9"], "1 3 5 b7 #9", optional: [5], tier: .advanced, .altered, popular: true),
        ChordType("7b13", "Dominant 7th flat 13th", symbols: ["7b13"], "1 3 5 b7 b13", optional: [5], tier: .exotic, .altered),
        ChordType("7#5#9", "Dominant 7th sharp 5 sharp 9", symbols: ["7#5#9", "7alt"], "1 3 #5 b7 #9", tier: .exotic, .altered),
        ChordType("7#5b9", "Dominant 7th sharp 5 flat 9", symbols: ["7#5b9"], "1 3 #5 b7 b9", tier: .exotic, .altered),
        ChordType("7b5b9", "Dominant 7th flat 5 flat 9", symbols: ["7b5b9"], "1 3 b5 b7 b9", tier: .exotic, .altered),
        ChordType("7b5#9", "Dominant 7th flat 5 sharp 9", symbols: ["7b5#9"], "1 3 b5 b7 #9", tier: .exotic, .altered),
        ChordType("7sus4b9", "Dominant 7th suspended 4th flat 9", symbols: ["7sus4b9", "phryg"], "1 4 5 b7 b9", optional: [5], tier: .exotic, .altered),
        ChordType("7b9#9", "Dominant 7th flat 9 sharp 9", symbols: ["7b9#9"], "1 3 b7 b9 #9", tier: .exotic, .altered),
        ChordType("9#5", "Dominant 9th sharp 5", symbols: ["9#5", "aug9", "+9"], "1 3 #5 b7 9", tier: .exotic, .altered),
        ChordType("9b5", "Dominant 9th flat 5", symbols: ["9b5"], "1 3 b5 b7 9", tier: .exotic, .altered),
        ChordType("7#9#11", "Dominant 7th sharp 9 sharp 11", symbols: ["7#9#11"], "1 3 5 b7 #9 #11", optional: [5], tier: .exotic, .altered),
        ChordType("13b5", "Dominant 13th flat 5", symbols: ["13b5"], "1 3 b5 b7 13", tier: .exotic, .altered),
        ChordType("maj9#5", "Augmented major 9th", symbols: ["maj9#5", "+M9"], "1 3 #5 7 9", tier: .exotic, .ninth),
        ChordType("m11b5", "Half-diminished 11th", symbols: ["m11b5", "ø11"], "1 b3 b5 b7 11", tier: .exotic, .eleventh),
        ChordType("7add11", "Dominant 7th added 11th", symbols: ["7add11", "7(11)"], "1 3 5 b7 11", optional: [5], tier: .exotic, .eleventh),
        ChordType("m7#5", "Minor 7th sharp 5", symbols: ["m7#5", "m7+5"], "1 b3 #5 b7", tier: .exotic, .seventh),
        ChordType("maj7sus4", "Major 7th suspended 4th", symbols: ["maj7sus4"], "1 4 5 7", optional: [5], tier: .exotic, .suspended),
        ChordType("augAdd9", "Augmented added 9th", symbols: ["aug(add9)", "+add9"], "1 3 #5 9", tier: .exotic, .added),
        ChordType("mb6", "Minor flat 6th", symbols: ["m(b6)", "mb6"], "1 b3 5 b6", tier: .exotic, .sixth),
        ChordType("quartal", "Quartal (stacked 4ths)", symbols: ["quartal", "4ths"], "1 4 b7", tier: .advanced, .suspended),
        ChordType("quartal4", "Quartal, four notes", symbols: ["quartal4", "4ths×4"], "1 4 b7 b10", tier: .exotic, .suspended),
    ]

    static let byID: [String: ChordType] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static let popular: [ChordType] = all.filter(\.isPopular)

    static func named(_ id: String) -> ChordType { byID[id]! }
}

/// A chord: a root plus a chord type.
public struct Chord: Hashable, Codable, Sendable, Identifiable, CustomStringConvertible {
    public let root: SpelledNote
    public let type: ChordType
    /// The lowest note when it isn't the root: an inversion (C/E) or a slash chord (C/D).
    public let bass: SpelledNote?

    public init(root: SpelledNote, type: ChordType, bass: SpelledNote? = nil) {
        self.root = root
        self.type = type
        self.bass = (bass?.pitchClass == root.pitchClass) ? nil : bass
    }

    public init(root: PitchClass, type: ChordType, style: AccidentalStyle = .sharps) {
        self.init(root: root.spelled(style), type: type)
    }

    /// The same chord with a different bass note. Chord tones keep their spelling (E in C/E).
    public func withBass(_ pitch: PitchClass?, style: AccidentalStyle = .sharps) -> Chord {
        guard let pitch, pitch != root.pitchClass else { return Chord(root: root, type: type) }
        let spelled = notes.first { $0.pitchClass == pitch } ?? pitch.spelled(style)
        return Chord(root: root, type: type, bass: spelled)
    }

    public var id: String { root.description + "|" + type.id + "|" + (bass?.description ?? "") }

    /// The pitch that must be the lowest note.
    public var bassPitch: PitchClass { bass?.pitchClass ?? root.pitchClass }

    /// The chord without its slash bass.
    public var rootPosition: Chord { Chord(root: root, type: type) }

    /// The bass note as a step above the root, such as 3 in C/E or 2 in C/D.
    public var bassInterval: Interval? {
        guard let bass else { return nil }
        if let tone = interval(of: bass.pitchClass, includeBass: false) { return tone }
        let steps = ((bass.letter.rawValue - root.letter.rawValue) % 7 + 7) % 7
        return Interval(degree: steps + 1, semitones: bass.pitchClass.semitones(above: root.pitchClass))
    }

    /// "1st inversion", "2nd inversion", "3rd inversion" or nil for other slash basses.
    public var inversionName: String? {
        guard let interval = bassInterval, type.intervals.contains(interval) else { return nil }
        switch (interval.degree - 1) % 7 + 1 {
        case 3: return "1st inversion"
        case 5: return "2nd inversion"
        case 7: return "3rd inversion"
        default: return nil
        }
    }

    private var slash: String { bass.map { "/" + $0.description } ?? "" }

    /// Chord name, for example "C#m7b5" or "C/E".
    public var symbol: String { root.description + type.symbol + slash }

    /// Chord name with real accidentals, for example "C♯m7♭5".
    public var prettySymbol: String {
        let rootText = root.pretty
        let suffix = type.symbol
            .replacingOccurrences(of: "#", with: "♯")
            .replacingOccurrences(of: "b", with: "♭")
            .replacingOccurrences(of: "♭♭", with: "𝄫")
        return rootText + suffix + (bass.map { "/" + $0.pretty } ?? "")
    }

    /// "C# Minor", the title shown above the fretboard. "C Major over E" for a slash chord.
    public var displayName: String {
        let base = root.pretty + " " + type.name
        guard let bass else { return base }
        return base + " over " + bass.pretty
    }

    /// Correctly spelled chord tones, for example C# E G#.
    public var notes: [SpelledNote] { type.intervals.map { root.adding($0) } }

    /// Every note that may sound, including a slash bass.
    public var pitchClasses: Set<PitchClass> { Set(notes.map(\.pitchClass)).union([bassPitch]) }

    public var requiredPitchClasses: Set<PitchClass> {
        Set(type.requiredIntervals.map { root.pitchClass + $0.semitones }).union([bassPitch])
    }

    public var description: String { symbol }

    /// The interval label ("1", "b3", "5" ...) of a pitch class in this chord, if it belongs.
    public func interval(of pitch: PitchClass) -> Interval? {
        interval(of: pitch, includeBass: true)
    }

    func interval(of pitch: PitchClass, includeBass: Bool) -> Interval? {
        if let tone = type.intervals.first(where: { (root.pitchClass + $0.semitones) == pitch }) { return tone }
        if includeBass, let bass, bass.pitchClass == pitch { return bassInterval }
        return nil
    }

    /// Spelled name of a pitch in this chord, falling back to a plain name.
    public func spelledNote(for pitch: PitchClass, style: AccidentalStyle = .sharps) -> SpelledNote {
        if let bass, bass.pitchClass == pitch { return bass }
        return notes.first { $0.pitchClass == pitch } ?? pitch.spelled(style)
    }
}
