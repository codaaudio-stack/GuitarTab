import Foundation

/// One of the 12 pitch classes, C = 0 ... B = 11.
public struct PitchClass: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let value: Int

    public init(_ value: Int) {
        self.value = ((value % 12) + 12) % 12
    }

    public static let all: [PitchClass] = (0..<12).map(PitchClass.init)

    public static func + (lhs: PitchClass, semitones: Int) -> PitchClass {
        PitchClass(lhs.value + semitones)
    }

    /// Semitones going up from `other` to `self`, in 0..<12.
    public func semitones(above other: PitchClass) -> Int {
        ((value - other.value) % 12 + 12) % 12
    }

    public static func < (lhs: PitchClass, rhs: PitchClass) -> Bool { lhs.value < rhs.value }

    static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    public func name(_ style: AccidentalStyle = .sharps) -> String {
        style == .sharps ? Self.sharpNames[value] : Self.flatNames[value]
    }

    /// The default spelling for this pitch class used as a root.
    public func spelled(_ style: AccidentalStyle = .sharps) -> SpelledNote {
        SpelledNote.parse(name(style))!
    }

    public var description: String { name() }
}

public enum AccidentalStyle: String, Codable, CaseIterable, Sendable {
    case sharps, flats
}

/// A natural note letter.
public enum Letter: Int, CaseIterable, Codable, Sendable {
    case c, d, e, f, g, a, b

    var naturalPitch: Int { [0, 2, 4, 5, 7, 9, 11][rawValue] }
    var symbol: String { ["C", "D", "E", "F", "G", "A", "B"][rawValue] }

    func advanced(by steps: Int) -> Letter {
        Letter(rawValue: ((rawValue + steps) % 7 + 7) % 7)!
    }
}

/// A note with a correct letter spelling, such as F♭ or E#.
public struct SpelledNote: Hashable, Codable, Sendable, CustomStringConvertible {
    public let letter: Letter
    /// -2 ... +2 (double flat to double sharp).
    public let accidental: Int

    public init(letter: Letter, accidental: Int) {
        self.letter = letter
        self.accidental = accidental
    }

    public var pitchClass: PitchClass { PitchClass(letter.naturalPitch + accidental) }

    public var description: String {
        let acc = accidental < 0 ? String(repeating: "b", count: -accidental) : String(repeating: "#", count: accidental)
        return letter.symbol + acc
    }

    /// Display form with real musical accidentals (♭ ♯ 𝄫 𝄪).
    public var pretty: String {
        description.replacingOccurrences(of: "##", with: "𝄪")
            .replacingOccurrences(of: "bb", with: "𝄫")
            .replacingOccurrences(of: "#", with: "♯")
            .replacingOccurrences(of: "b", with: "♭") // letters are uppercase, so only accidentals change
    }

    public static func parse(_ text: String) -> SpelledNote? {
        guard let first = text.first,
              let letter = Letter.allCases.first(where: { $0.symbol == String(first).uppercased() }) else { return nil }
        var acc = 0
        for ch in text.dropFirst() {
            switch ch {
            case "#", "♯": acc += 1
            case "b", "♭": acc -= 1
            default: return nil
            }
        }
        return SpelledNote(letter: letter, accidental: acc)
    }

    /// Spells the note that lies `interval` above this one.
    public func adding(_ interval: Interval) -> SpelledNote {
        let newLetter = letter.advanced(by: interval.degree - 1)
        let target = (pitchClass.value + interval.semitones) % 12
        var diff = ((target - newLetter.naturalPitch) % 12 + 12) % 12
        if diff > 6 { diff -= 12 }
        return SpelledNote(letter: newLetter, accidental: diff)
    }
}

/// A chord or scale step, such as b3 or #11.
public struct Interval: Hashable, Codable, Sendable, CustomStringConvertible {
    /// Scale degree number (1, 2, 3 ... 13).
    public let degree: Int
    /// Semitones above the root (may exceed 12 for extensions).
    public let semitones: Int

    public init(degree: Int, semitones: Int) {
        self.degree = degree
        self.semitones = semitones
    }

    public var pitchOffset: Int { semitones % 12 }

    /// The natural (major / perfect) size of each degree.
    static func naturalSemitones(degree: Int) -> Int {
        let simple = (degree - 1) % 7
        return [0, 2, 4, 5, 7, 9, 11][simple] + 12 * ((degree - 1) / 7)
    }

    public var description: String {
        if degree == 1 { return "1" }
        let diff = semitones - Interval.naturalSemitones(degree: degree)
        let prefix: String
        switch diff {
        case -2: prefix = "bb"
        case -1: prefix = "b"
        case 1: prefix = "#"
        default: prefix = ""
        }
        return prefix + String(degree)
    }

    /// Full name such as "Minor 3rd" or "Perfect 5th". The root is called "Root".
    public var fullName: String {
        if degree == 1 { return "Root" }
        let simple = (degree - 1) % 7 + 1
        let perfect = [1, 4, 5].contains(simple)
        let diff = semitones - Interval.naturalSemitones(degree: degree)
        let quality: String
        switch (perfect, diff) {
        case (true, 0): quality = "Perfect"
        case (true, -1), (false, -2): quality = "Diminished"
        case (false, -1): quality = "Minor"
        case (false, 0): quality = "Major"
        case (_, 1): quality = "Augmented"
        case (_, -2): quality = "Doubly diminished"
        default: quality = diff > 0 ? "Doubly augmented" : "Diminished"
        }
        return quality + " " + Interval.ordinal(degree)
    }

    /// The job this step does in a chord, for example "3rd", "7th", "9th".
    static func ordinal(_ n: Int) -> String {
        switch n % 100 {
        case 11, 12, 13: return "\(n)th"
        default:
            switch n % 10 {
            case 1: return "\(n)st"
            case 2: return "\(n)nd"
            case 3: return "\(n)rd"
            default: return "\(n)th"
            }
        }
    }

    /// Parses "1", "b3", "#11", "bb7" and so on.
    public static func parse(_ text: String) -> Interval? {
        var shift = 0
        var digits = Substring(text)
        while let c = digits.first, c == "b" || c == "#" {
            shift += (c == "b") ? -1 : 1
            digits = digits.dropFirst()
        }
        guard let degree = Int(digits), degree >= 1 else { return nil }
        return Interval(degree: degree, semitones: naturalSemitones(degree: degree) + shift)
    }

    /// Builds intervals from a space-separated formula, for example "1 b3 5 b7".
    public static func formula(_ text: String) -> [Interval] {
        text.split(separator: " ").map { Interval.parse(String($0))! }
    }

    /// The scale-degree label for a semitone offset from the root, as used for scales.
    public static func scaleStep(semitones: Int, degree: Int) -> Interval {
        Interval(degree: degree, semitones: semitones)
    }
}
