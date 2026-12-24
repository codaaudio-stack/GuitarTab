import XCTest
@testable import GuitarKit

final class LateStringTests: XCTestCase {
    private func frame(_ notes: [(Int, Float)], level: Float = 0.1) -> PolyphonicFrame {
        PolyphonicFrame(notes: notes.map { DetectedNote(midi: $0.0, frequency: 440 * pow(2, Double($0.0 - 69) / 12), strength: $0.1) }, level: level, onset: 0)
    }

    /// D♭ x-4-6-6-6-4 strummed slowly: the high E's G♯4 (the C♯3's twelfth) rings in after the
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
                else { f = frame(low + [(late, 0.6)], level: 0.1) }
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

    /// The strum's own loud twelfth over the bass counts as struck; one left ringing from before
    /// the strum (on the new bass's harmonic) doesn't.
    func testLoudTwelfthCountsOnlyWhenStruckNow() {
        let tones = Set([1, 5, 8].map { PitchClass($0) })
        let chord: [(Int, Float)] = [(49, 1), (56, 0.8), (61, 0.7), (65, 0.6), (68, 0.8)]
        // Struck together.
        var onsets = NoteOnsets()
        var frames: [PolyphonicFrame] = []
        for i in 0..<10 { let f = frame(i < 2 ? [] : chord, level: i < 2 ? 0.001 : 0.1); onsets.process(f, time: Double(i) * 0.02); frames.append(f) }
        XCTAssertTrue(ChordRecognizer.struck(frames, onsets: onsets, since: 0, tones: tones).contains(68))
        // G♯4 ringing from before; then C♯ F G♯ strings struck below it.
        onsets = NoteOnsets(); frames = []
        for i in 0..<40 {
            let t = Double(i) * 0.02
            let f = i < 25 ? frame([(68, 1)], level: 0.05) : frame([(49, 1), (56, 0.8), (61, 0.7), (65, 0.6), (68, 0.7)], level: 0.1)
            onsets.process(f, time: t); frames.append(f)
        }
        XCTAssertFalse(ChordRecognizer.struck(Array(frames.suffix(12)), onsets: onsets, since: 0.5, tones: tones).contains(68))
        // A quiet twelfth is the bass's harmonic: not a string.
        XCTAssertFalse(ChordRecognizer.loudOvertoneStrings([frame([(49, 1), (56, 0.8), (61, 0.7), (68, 0.3)])], tones: tones).contains(68))
        XCTAssertTrue(ChordRecognizer.loudOvertoneStrings([frame([(49, 1), (56, 0.8), (61, 0.7), (68, 0.7)])], tones: tones).contains(68))
    }
}
