import XCTest
@testable import GuitarKit

final class NoteTests: XCTestCase {
    func testChordSpelling() {
        let csMinor = Chord(root: SpelledNote.parse("C#")!, type: .named("m"))
        XCTAssertEqual(csMinor.notes.map(\.description), ["C#", "E", "G#"])
        XCTAssertEqual(csMinor.type.formula, "1-b3-5")

        let dbMinor = Chord(root: SpelledNote.parse("Db")!, type: .named("m"))
        XCTAssertEqual(dbMinor.notes.map(\.description), ["Db", "Fb", "Ab"])

        let bDim7 = Chord(root: SpelledNote.parse("B")!, type: .named("dim7"))
        XCTAssertEqual(bDim7.notes.map(\.description), ["B", "D", "F", "Ab"])

        let g13 = Chord(root: SpelledNote.parse("G")!, type: .named("13"))
        XCTAssertEqual(g13.notes.map(\.description), ["G", "B", "D", "F", "A", "E"])
    }

    func testIntervalNames() {
        XCTAssertEqual(Interval.parse("1")!.fullName, "Root")
        XCTAssertEqual(Interval.parse("b3")!.fullName, "Minor 3rd")
        XCTAssertEqual(Interval.parse("4")!.fullName, "Perfect 4th")
        XCTAssertEqual(Interval.parse("b5")!.fullName, "Diminished 5th")
        XCTAssertEqual(Interval.parse("#5")!.fullName, "Augmented 5th")
        XCTAssertEqual(Interval.parse("bb7")!.fullName, "Diminished 7th")
        XCTAssertEqual(Interval.parse("b7")!.fullName, "Minor 7th")
        XCTAssertEqual(Interval.parse("#11")!.fullName, "Augmented 11th")
        XCTAssertEqual(Interval.parse("13")!.fullName, "Major 13th")
    }

    func testPrettySymbols() {
        let chord = Chord(root: SpelledNote.parse("Bb")!, type: .named("m7b5"))
        XCTAssertEqual(chord.symbol, "Bbm7b5")
        XCTAssertEqual(chord.prettySymbol, "B♭m7♭5")
        XCTAssertEqual(chord.displayName, "B♭ Half-diminished")
    }

    func testCatalogIsConsistent() {
        XCTAssertEqual(Set(ChordType.all.map(\.id)).count, ChordType.all.count, "chord ids must be unique")
        XCTAssertGreaterThanOrEqual(ChordType.all.count, 60)
        for type in ChordType.all {
            XCTAssertEqual(type.intervals.first?.degree, 1, "\(type.id) must start on the root")
        }
        // No two chord types with the same notes and the same name style.
        let sets = ChordType.all.map { Set($0.intervals.map(\.pitchOffset)) }
        XCTAssertEqual(Set(sets).count, sets.count, "every chord type should have a distinct sound")
    }

    func testScaleCatalogHasNoDuplicates() {
        XCTAssertEqual(Set(ScaleType.all.map(\.id)).count, ScaleType.all.count)
        let sets = ScaleType.all.map { $0.steps.map(\.pitchOffset) }
        XCTAssertEqual(Set(sets).count, sets.count, "two scales share the same notes")
        for scale in ScaleType.all {
            let offsets = scale.steps.map(\.semitones)
            XCTAssertEqual(offsets, offsets.sorted(), "\(scale.id) steps must ascend")
        }
    }
}

final class VoicingTests: XCTestCase {
    func shapes(_ root: String, _ type: String, tuning: Tuning = .standard) -> [String] {
        let chord = Chord(root: SpelledNote.parse(root)!, type: .named(type))
        return VoicingGenerator.voicings(for: chord, tuning: tuning).map(\.shape)
    }

    func testFindsCommonOpenShapes() {
        XCTAssertTrue(shapes("C", "maj").contains("x32010"))
        XCTAssertTrue(shapes("G", "maj").contains("320003"))
        XCTAssertTrue(shapes("E", "maj").contains("022100"))
        XCTAssertTrue(shapes("A", "m").contains("x02210"))
        XCTAssertTrue(shapes("D", "maj").contains("xx0232"))
        XCTAssertTrue(shapes("E", "m7").contains("022030") || shapes("E", "m7").contains("020000"))
    }

    func testFindsBarreShapes() {
        XCTAssertTrue(shapes("F", "maj").contains("133211"))
        XCTAssertTrue(shapes("C#", "m").contains("x46654"))
    }

    func testEasiestCMajorIsTheOpenShape() {
        XCTAssertEqual(shapes("C", "maj").first, "x32010")
    }

    func testClassicShapesComeFirst() {
        XCTAssertEqual(shapes("C#", "m").first, "x46654")
        XCTAssertEqual(shapes("F", "maj").first, "133211")
        XCTAssertEqual(shapes("G", "maj").first, "320003")
        XCTAssertEqual(shapes("E", "m").first, "022000")
    }

    func testBarreAndFingers() {
        let chord = Chord(root: SpelledNote.parse("F")!, type: .named("maj"))
        let f = VoicingGenerator.voicings(for: chord, tuning: .standard).first { $0.shape == "133211" }!
        XCTAssertEqual(f.barres.first?.finger, 1)
        XCTAssertEqual(f.barres.first?.fret, 1)
        XCTAssertEqual(f.fingers, [1, 3, 4, 2, 1, 1])
    }

    func testEveryVoicingContainsTheChordAndRootInBass() {
        let tuning = Tuning.standard
        var missing: [String] = []
        defer { XCTAssertEqual(missing, [], "no voicings found") }
        for type in ChordType.all {
            for rootValue in [0, 4, 9] {
                let chord = Chord(root: PitchClass(rootValue), type: type)
                let voicings = VoicingGenerator.voicings(for: chord, tuning: tuning)
                if voicings.isEmpty { missing.append(chord.symbol) }
                for v in voicings {
                    let pcs = Set(v.midiNotes(in: tuning).map(PitchClass.init))
                    XCTAssertTrue(chord.requiredPitchClasses.isSubset(of: pcs), "\(chord.symbol) \(v.shape)")
                    XCTAssertTrue(pcs.isSubset(of: chord.pitchClasses), "\(chord.symbol) \(v.shape)")
                    XCTAssertEqual(PitchClass(v.midiNotes(in: tuning).first!), chord.root.pitchClass)
                    XCTAssertLessThanOrEqual(Set(v.fingers.compactMap { $0 }).count, 4)
                }
            }
        }
    }

    func testInversionsAndSlashChords() {
        let c = Chord(root: SpelledNote.parse("C")!, type: .named("maj"))
        let cOverE = c.withBass(PitchClass(4))
        XCTAssertEqual(cOverE.symbol, "C/E")
        XCTAssertEqual(cOverE.inversionName, "1st inversion")
        XCTAssertEqual(cOverE.displayName, "C Major over E")
        let shapes = VoicingGenerator.voicings(for: cOverE, tuning: .standard).map(\.shape)
        XCTAssertTrue(shapes.contains("032010"), "\(shapes)")

        let cOverD = c.withBass(PitchClass(2))
        XCTAssertNil(cOverD.inversionName)
        XCTAssertEqual(cOverD.bassInterval?.description, "2")
        let dVoicings = VoicingGenerator.voicings(for: cOverD, tuning: .standard)
        XCTAssertFalse(dVoicings.isEmpty)
        for v in dVoicings {
            XCTAssertEqual(PitchClass(v.midiNotes(in: .standard).first!), PitchClass(2))
        }

        let gOverF = Chord(root: SpelledNote.parse("G")!, type: .named("7")).withBass(PitchClass(5))
        XCTAssertEqual(gOverF.inversionName, "3rd inversion")
        XCTAssertEqual(gOverF.symbol, "G7/F")

        // A bass equal to the root is just the plain chord.
        XCTAssertNil(c.withBass(PitchClass(0)).bass)
    }

    func testOtherTunings() {
        XCTAssertTrue(shapes("D", "maj", tuning: .dropD).contains("000232"))
        XCTAssertTrue(shapes("G", "maj", tuning: .openG).contains("000000") || shapes("G", "maj", tuning: .openG).contains("x00000"))
        let seven = shapes("B", "5", tuning: .sevenStringStandard)
        XCTAssertFalse(seven.isEmpty)
    }
}

final class ScaleTests: XCTestCase {
    func testPentatonicNotes() {
        let scale = Scale(root: SpelledNote.parse("C")!, type: .named("majorPent"))
        XCTAssertEqual(scale.notes.map(\.description), ["C", "D", "E", "G", "A"])
    }

    func testModesSpelling() {
        let scale = Scale(root: SpelledNote.parse("F#")!, type: .named("phrygianDom"))
        XCTAssertEqual(scale.notes.map(\.description), ["F#", "G", "A#", "B", "C#", "D", "E"])
    }

    func testPositionsInRange() {
        let scale = Scale(root: SpelledNote.parse("A")!, type: .named("minorPent"))
        let positions = scale.positions(in: 5...8, tuning: .standard)
        // The classic box 1 shape: two notes per string.
        XCTAssertEqual(positions.count, 12)
        XCTAssertEqual(positions.first, FretPosition(string: 0, fret: 5))
        XCTAssertEqual(positions.last, FretPosition(string: 5, fret: 8))
    }
}
