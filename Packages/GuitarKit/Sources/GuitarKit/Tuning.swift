import Foundation

/// A guitar tuning. Strings are listed from the lowest-pitched string to the highest.
public struct Tuning: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    /// MIDI note numbers of the open strings, low to high.
    public let openNotes: [Int]

    public init(id: String, name: String, openNotes: [Int]) {
        self.id = id
        self.name = name
        self.openNotes = openNotes
    }

    public var stringCount: Int { openNotes.count }

    public func midiNote(string: Int, fret: Int) -> Int { openNotes[string] + fret }

    public func pitchClass(string: Int, fret: Int) -> PitchClass { PitchClass(midiNote(string: string, fret: fret)) }

    /// Open-string letter names, low to high (for example E A D G B E).
    public var stringNames: [String] { openNotes.map { PitchClass($0).name() } }

    /// Short label such as "EADGBE".
    public var notation: String { stringNames.joined() }
}

public extension Tuning {
    // MIDI: E2 = 40, A2 = 45, D3 = 50, G3 = 55, B3 = 59, E4 = 64, B1 = 35
    static let standard = Tuning(id: "standard", name: "Standard", openNotes: [40, 45, 50, 55, 59, 64])
    static let halfStepDown = Tuning(id: "halfStepDown", name: "Half step down", openNotes: [39, 44, 49, 54, 58, 63])
    static let wholeStepDown = Tuning(id: "wholeStepDown", name: "Whole step down", openNotes: [38, 43, 48, 53, 57, 62])
    static let dropD = Tuning(id: "dropD", name: "Drop D", openNotes: [38, 45, 50, 55, 59, 64])
    static let dropC = Tuning(id: "dropC", name: "Drop C", openNotes: [36, 43, 48, 53, 57, 62])
    static let doubleDropD = Tuning(id: "doubleDropD", name: "Double drop D", openNotes: [38, 45, 50, 55, 59, 62])
    static let dadgad = Tuning(id: "dadgad", name: "DADGAD", openNotes: [38, 45, 50, 55, 57, 62])
    static let openG = Tuning(id: "openG", name: "Open G", openNotes: [38, 43, 50, 55, 59, 62])
    static let openD = Tuning(id: "openD", name: "Open D", openNotes: [38, 45, 50, 54, 57, 62])
    static let openE = Tuning(id: "openE", name: "Open E", openNotes: [40, 47, 52, 56, 59, 64])
    static let openA = Tuning(id: "openA", name: "Open A", openNotes: [40, 45, 52, 57, 61, 64])
    static let openC = Tuning(id: "openC", name: "Open C", openNotes: [36, 43, 48, 55, 60, 64])
    static let sevenStringStandard = Tuning(id: "sevenStandard", name: "7-string standard", openNotes: [35, 40, 45, 50, 55, 59, 64])
    static let sevenStringDropA = Tuning(id: "sevenDropA", name: "7-string drop A", openNotes: [33, 40, 45, 50, 55, 59, 64])

    static let presets: [Tuning] = [
        .standard, .halfStepDown, .wholeStepDown, .dropD, .dropC, .doubleDropD, .dadgad,
        .openG, .openD, .openE, .openA, .openC, .sevenStringStandard, .sevenStringDropA,
    ]

    static func preset(id: String) -> Tuning? { presets.first { $0.id == id } }
}
