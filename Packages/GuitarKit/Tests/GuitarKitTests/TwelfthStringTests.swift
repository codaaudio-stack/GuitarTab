import XCTest
@testable import GuitarKit

final class TwelfthStringTests: XCTestCase {
    private func frame(_ notes: [(Int, Float)], level: Float = 0.1) -> PolyphonicFrame {
        PolyphonicFrame(notes: notes.map { DetectedNote(midi: $0.0, frequency: 440 * pow(2, Double($0.0 - 69) / 12), strength: $0.1) }, level: level, onset: 0)
    }

    private func run(_ chordNotes: [(Int, Float)], chord: Chord, shape: [Int]) -> [Int] {
        var onsets = NoteOnsets(); var frames: [PolyphonicFrame] = []
        for i in 0..<20 {
            let f = i < 5 ? frame([], level: 0.001) : frame(chordNotes)
            onsets.process(f, time: Double(i) * 0.02); frames.append(f)
        }
        return ChordRecognizer.heardAsTwelfth(Array(frames.suffix(8)), onsets: onsets, since: 0, chord: chord, shape: shape)
    }

    /// Gsus4 3-3-0-0-1-3 with the open D heard only as A4: the D counts. Without the A4 (the D
    /// didn't ring) it doesn't, and a heard D needs no help.
    func testOpenDHeardAsItsTwelfth() {
        let sus4 = Chord(root: PitchClass(7), type: ChordType.all.first { $0.id == "sus4" }!)
        let shape = [43, 48, 50, 55, 60, 67]
        let base: [(Int, Float)] = [(43, 0.4), (48, 0.4), (55, 1), (60, 0.6), (67, 0.8)]
        XCTAssertEqual(run(base + [(69, 0.3)], chord: sus4, shape: shape), [50])
        XCTAssertEqual(run(base, chord: sus4, shape: shape), [])
        XCTAssertEqual(run(base + [(50, 0.3), (69, 0.3)], chord: sus4, shape: shape), [])
        // C5/G 3-3-x-0-1-3 has no D in its shape: an A4 changes nothing.
        let five = Chord(root: PitchClass(0), type: ChordType.all.first { $0.id == "5" }!).withBass(PitchClass(7))
        XCTAssertEqual(run(base + [(69, 0.3)], chord: five, shape: [43, 48, 55, 60, 67]), [])
    }
}
