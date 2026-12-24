import XCTest
@testable import GuitarKit

final class LateStringTests: XCTestCase {
    private func frame(_ notes: [(Int, Float)], level: Float = 0.1) -> PolyphonicFrame {
        PolyphonicFrame(notes: notes.map { DetectedNote(midi: $0.0, frequency: 440 * pow(2, Double($0.0 - 69) / 12), strength: $0.1) }, level: level, onset: 0)
    }

    /// D♭ x-4-6-6-6-4 strummed slowly: the high E's G♯4 (the C♯3's twelfth, here the loudest
    /// note, as in the recording) rings in after the
    /// name, the refine and the settle. It joins the notes, so the shape shown can be the one
    /// played; the name and bass stay. A late note outside the chord doesn't join.
    func testLateHighStringJoinsTheNotes() {
        for (late, joins) in [(68, true), (70, false)] {
            let follower = ChordFollower()
            let low: [(Int, Float)] = [(49, 1), (56, 0.8), (61, 0.7), (65, 0.6)]
            for i in 0..<100 {
                let t = Double(i) * 0.02
                let f: PolyphonicFrame
                if t < 0.3 { f = frame([], level: 0.001) }
                else if t < 1.3 { f = frame(low, level: 0.1) }
                else { f = frame(low + [(late, 1.0)], level: 0.1) }
                follower.process(f, time: t)
            }
            let s = follower.read()
            XCTAssertEqual(s.sequence, 1)
            XCTAssertEqual(s.chord?.root.pitchClass, PitchClass(1))
            XCTAssertEqual(s.chord?.type.id, "maj")
            XCTAssertEqual(s.notes.contains(late), joins, "late \(late): notes \(s.notes)")
            XCTAssertEqual(s.notes.first, 49)
        }
    }

    /// Dm x-x-0-2-3-1: a D5 an octave over the ringing D4, and quieter, is its harmonic: it
    /// doesn't join, so the shape doesn't jump to the 10th fret.
    func testQuietLateOctaveDoesNotJoin() {
        let follower = ChordFollower()
        let dm: [(Int, Float)] = [(50, 0.9), (57, 1), (62, 0.8), (65, 0.7)]
        for i in 0..<100 {
            let t = Double(i) * 0.02
            let f = t < 0.3 ? frame([], level: 0.001) : t < 1.3 ? frame(dm, level: 0.1) : frame(dm + [(74, 0.5)], level: 0.1)
            follower.process(f, time: t)
        }
        XCTAssertEqual(follower.read().chord?.type.id, "m")
        XCTAssertFalse(follower.read().notes.contains(74), "notes \(follower.read().notes)")
    }
}
