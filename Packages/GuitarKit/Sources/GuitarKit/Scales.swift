import Foundation

public enum ScaleFamily: String, Codable, CaseIterable, Sendable {
    case major = "Major modes"
    case melodicMinor = "Melodic minor modes"
    case harmonicMinor = "Harmonic minor modes"
    case harmonicMajor = "Harmonic major modes"
    case doubleHarmonic = "Double harmonic modes"
    case pentatonic = "Pentatonic"
    case blues = "Blues"
    case bebop = "Bebop"
    case symmetric = "Symmetric"
    case world = "World and exotic"
}

/// A scale type defined by its steps above the root.
public struct ScaleType: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let aliases: [String]
    public let family: ScaleFamily
    /// Steps above the root, for example "1 2 b3 4 5 b6 b7".
    public let steps: [Interval]

    init(_ id: String, _ name: String, _ family: ScaleFamily, _ formula: String, aliases: [String] = []) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.family = family
        self.steps = Interval.formula(formula)
    }

    public var formula: String { steps.map(\.description).joined(separator: " ") }
    public var noteCount: Int { steps.count }
}

public extension ScaleType {
    static let all: [ScaleType] = [
        // Major modes
        ScaleType("major", "Major", .major, "1 2 3 4 5 6 7", aliases: ["Ionian"]),
        ScaleType("dorian", "Dorian", .major, "1 2 b3 4 5 6 b7"),
        ScaleType("phrygian", "Phrygian", .major, "1 b2 b3 4 5 b6 b7"),
        ScaleType("lydian", "Lydian", .major, "1 2 3 #4 5 6 7"),
        ScaleType("mixolydian", "Mixolydian", .major, "1 2 3 4 5 6 b7"),
        ScaleType("minor", "Natural Minor", .major, "1 2 b3 4 5 b6 b7", aliases: ["Aeolian"]),
        ScaleType("locrian", "Locrian", .major, "1 b2 b3 4 b5 b6 b7"),
        // Melodic minor modes
        ScaleType("melodicMinor", "Melodic Minor", .melodicMinor, "1 2 b3 4 5 6 7", aliases: ["Jazz Minor"]),
        ScaleType("dorianb2", "Dorian b2", .melodicMinor, "1 b2 b3 4 5 6 b7", aliases: ["Phrygian #6"]),
        ScaleType("lydianAug", "Lydian Augmented", .melodicMinor, "1 2 3 #4 #5 6 7"),
        ScaleType("lydianDom", "Lydian Dominant", .melodicMinor, "1 2 3 #4 5 6 b7", aliases: ["Overtone", "Acoustic"]),
        ScaleType("mixob6", "Mixolydian b6", .melodicMinor, "1 2 3 4 5 b6 b7", aliases: ["Hindu", "Aeolian Dominant"]),
        ScaleType("locrian#2", "Locrian #2", .melodicMinor, "1 2 b3 4 b5 b6 b7", aliases: ["Half-Diminished"]),
        ScaleType("altered", "Altered", .melodicMinor, "1 b2 b3 b4 b5 b6 b7", aliases: ["Super Locrian"]),
        // Harmonic minor modes
        ScaleType("harmonicMinor", "Harmonic Minor", .harmonicMinor, "1 2 b3 4 5 b6 7"),
        ScaleType("locrian#6", "Locrian #6", .harmonicMinor, "1 b2 b3 4 b5 6 b7"),
        ScaleType("ionian#5", "Ionian #5", .harmonicMinor, "1 2 3 4 #5 6 7"),
        ScaleType("dorian#4", "Dorian #4", .harmonicMinor, "1 2 b3 #4 5 6 b7", aliases: ["Ukrainian Dorian", "Romanian Minor"]),
        ScaleType("phrygianDom", "Phrygian Dominant", .harmonicMinor, "1 b2 3 4 5 b6 b7", aliases: ["Spanish", "Freygish", "Hijaz", "Gypsy Major"]),
        ScaleType("lydian#2", "Lydian #2", .harmonicMinor, "1 #2 3 #4 5 6 7"),
        ScaleType("ultralocrian", "Ultralocrian", .harmonicMinor, "1 b2 b3 b4 b5 b6 bb7", aliases: ["Altered Diminished"]),
        // Harmonic major modes
        ScaleType("harmonicMajor", "Harmonic Major", .harmonicMajor, "1 2 3 4 5 b6 7"),
        ScaleType("dorianb5", "Dorian b5", .harmonicMajor, "1 2 b3 4 b5 6 b7"),
        ScaleType("phrygianb4", "Phrygian b4", .harmonicMajor, "1 b2 b3 b4 5 b6 b7"),
        ScaleType("lydianb3", "Lydian b3", .harmonicMajor, "1 2 b3 #4 5 6 7"),
        ScaleType("mixolydianb2", "Mixolydian b2", .harmonicMajor, "1 b2 3 4 5 6 b7"),
        ScaleType("lydianAug#2", "Lydian Augmented #2", .harmonicMajor, "1 #2 3 #4 #5 6 7"),
        ScaleType("locrianbb7", "Locrian bb7", .harmonicMajor, "1 b2 b3 4 b5 b6 bb7"),
        // Double harmonic modes
        ScaleType("doubleHarmonic", "Double Harmonic Major", .doubleHarmonic, "1 b2 3 4 5 b6 7", aliases: ["Byzantine", "Arabic", "Bhairav"]),
        ScaleType("lydian#2#6", "Lydian #2 #6", .doubleHarmonic, "1 #2 3 #4 5 #6 7"),
        ScaleType("ultraphrygian", "Ultraphrygian", .doubleHarmonic, "1 b2 b3 b4 5 b6 bb7"),
        ScaleType("hungarianMinor", "Hungarian Minor", .doubleHarmonic, "1 2 b3 #4 5 b6 7", aliases: ["Gypsy Minor", "Double Harmonic Minor", "Algerian"]),
        ScaleType("oriental", "Oriental", .doubleHarmonic, "1 b2 3 4 b5 6 b7"),
        ScaleType("ionian#2#5", "Ionian #2 #5", .doubleHarmonic, "1 #2 3 4 #5 6 7"),
        ScaleType("locrianbb3bb7", "Locrian bb3 bb7", .doubleHarmonic, "1 b2 bb3 4 b5 b6 bb7"),
        // Pentatonic
        ScaleType("majorPent", "Major Pentatonic", .pentatonic, "1 2 3 5 6"),
        ScaleType("minorPent", "Minor Pentatonic", .pentatonic, "1 b3 4 5 b7"),
        ScaleType("suspendedPent", "Suspended Pentatonic", .pentatonic, "1 2 4 5 b7", aliases: ["Egyptian"]),
        ScaleType("manGong", "Blues Minor Pentatonic", .pentatonic, "1 b3 4 b6 b7", aliases: ["Man Gong"]),
        ScaleType("ritusen", "Blues Major Pentatonic", .pentatonic, "1 2 4 5 6", aliases: ["Ritusen", "Japanese Yo"]),
        ScaleType("dominantPent", "Dominant Pentatonic", .pentatonic, "1 2 3 5 b7"),
        ScaleType("minor6Pent", "Minor 6 Pentatonic", .pentatonic, "1 b3 4 5 6"),
        ScaleType("majorb6Pent", "Major b6 Pentatonic", .pentatonic, "1 2 3 5 b6"),
        ScaleType("hirajoshi", "Hirajoshi", .pentatonic, "1 2 b3 5 b6"),
        ScaleType("inSen", "In Sen", .pentatonic, "1 b2 4 5 b7"),
        ScaleType("iwato", "Iwato", .pentatonic, "1 b2 4 b5 b7"),
        ScaleType("kumoi", "Kumoi", .pentatonic, "1 2 b3 5 6"),
        ScaleType("pelog", "Pelog", .pentatonic, "1 b2 b3 5 b6", aliases: ["Balinese"]),
        ScaleType("chinese", "Chinese", .pentatonic, "1 3 #4 5 7"),
        // Blues
        ScaleType("blues", "Minor Blues", .blues, "1 b3 4 b5 5 b7", aliases: ["Blues"]),
        ScaleType("majorBlues", "Major Blues", .blues, "1 2 b3 3 5 6"),
        ScaleType("blues9", "Nine-tone Blues", .blues, "1 2 b3 3 4 b5 5 6 b7"),
        // Bebop
        ScaleType("bebopDominant", "Bebop Dominant", .bebop, "1 2 3 4 5 6 b7 7"),
        ScaleType("bebopMajor", "Bebop Major", .bebop, "1 2 3 4 5 #5 6 7"),
        ScaleType("bebopDorian", "Bebop Dorian", .bebop, "1 2 b3 3 4 5 6 b7"),
        ScaleType("bebopMelodicMinor", "Bebop Melodic Minor", .bebop, "1 2 b3 4 5 #5 6 7"),
        ScaleType("bebopHarmonicMinor", "Bebop Harmonic Minor", .bebop, "1 2 b3 4 5 b6 b7 7"),
        // Symmetric
        ScaleType("wholeTone", "Whole Tone", .symmetric, "1 2 3 #4 #5 b7"),
        ScaleType("dimHW", "Diminished Half-Whole", .symmetric, "1 b2 b3 3 #4 5 6 b7", aliases: ["Dominant Diminished"]),
        ScaleType("dimWH", "Diminished Whole-Half", .symmetric, "1 2 b3 4 b5 b6 6 7"),
        ScaleType("augmented", "Augmented", .symmetric, "1 b3 3 5 #5 7"),
        ScaleType("tritone", "Tritone", .symmetric, "1 b2 3 b5 5 b7"),
        ScaleType("sixTone", "Six-tone Symmetrical", .symmetric, "1 b2 3 4 #5 6"),
        ScaleType("chromatic", "Chromatic", .symmetric, "1 b2 2 b3 3 4 b5 5 b6 6 b7 7"),
        // World and exotic
        ScaleType("hungarianMajor", "Hungarian Major", .world, "1 #2 3 #4 5 6 b7"),
        ScaleType("neapolitanMajor", "Neapolitan Major", .world, "1 b2 b3 4 5 6 7"),
        ScaleType("neapolitanMinor", "Neapolitan Minor", .world, "1 b2 b3 4 5 b6 7"),
        ScaleType("enigmatic", "Enigmatic", .world, "1 b2 3 #4 #5 #6 7"),
        ScaleType("persian", "Persian", .world, "1 b2 3 4 b5 b6 7"),
        ScaleType("majorLocrian", "Major Locrian", .world, "1 2 3 4 b5 b6 b7", aliases: ["Arabian"]),
        ScaleType("leadingWholeTone", "Leading Whole Tone", .world, "1 2 3 #4 #5 #6 7"),
        ScaleType("prometheus", "Prometheus", .world, "1 2 3 #4 6 b7"),
        ScaleType("spanish8", "Spanish 8-tone", .world, "1 b2 #2 3 4 b5 b6 b7"),
        ScaleType("flamenco", "Flamenco", .world, "1 b2 b3 3 4 5 b6 b7"),
        ScaleType("todi", "Todi", .world, "1 b2 b3 #4 5 b6 7"),
        ScaleType("marva", "Marva", .world, "1 b2 3 #4 5 6 7"),
        ScaleType("purvi", "Purvi", .world, "1 b2 3 #4 5 b6 7"),
        ScaleType("istrian", "Istrian", .world, "1 b2 b3 b4 b5 5"),
    ]

    static let byID: [String: ScaleType] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func named(_ id: String) -> ScaleType { byID[id]! }
}

/// A scale on a specific root.
public struct Scale: Hashable, Codable, Sendable, Identifiable {
    public let root: SpelledNote
    public let type: ScaleType

    public init(root: SpelledNote, type: ScaleType) {
        self.root = root
        self.type = type
    }

    public init(root: PitchClass, type: ScaleType, style: AccidentalStyle = .sharps) {
        self.init(root: root.spelled(style), type: type)
    }

    public var id: String { root.description + "|" + type.id }
    public var displayName: String { root.pretty + " " + type.name }
    public var notes: [SpelledNote] { type.steps.map { root.adding($0) } }
    public var pitchClasses: Set<PitchClass> { Set(notes.map(\.pitchClass)) }

    public func step(of pitch: PitchClass) -> Interval? {
        type.steps.first { (root.pitchClass + $0.semitones) == pitch }
    }
}

/// A note position on the neck.
public struct FretPosition: Hashable, Codable, Sendable {
    public let string: Int
    public let fret: Int

    public init(string: Int, fret: Int) {
        self.string = string
        self.fret = fret
    }
}

public extension Scale {
    /// Every scale note inside a fret range, low string to high string, low fret to high fret.
    func positions(in frets: ClosedRange<Int>, tuning: Tuning) -> [FretPosition] {
        var result: [FretPosition] = []
        for string in 0..<tuning.stringCount {
            for fret in frets where pitchClasses.contains(tuning.pitchClass(string: string, fret: fret)) {
                result.append(FretPosition(string: string, fret: fret))
            }
        }
        return result
    }

    /// Positions ordered as one ascending run then back down, for the tab view.
    func ascendingDescendingRun(in frets: ClosedRange<Int>, tuning: Tuning) -> [FretPosition] {
        let up = positions(in: frets, tuning: tuning)
        return up + up.reversed().dropFirst()
    }
}
