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

    /// The strum's own loud twelfth over the bass counts as struck; one left ringing from before
    /// the strum (on the new bass's harmonic) doesn't, nor a single note's loud twelfth.
    func testLoudTwelfthCountsOnlyWhenStruckNow() {
        let tones = Set([1, 5, 8].map { PitchClass($0) })
        func run(_ before: [(Int, Float)], _ chord: [(Int, Float)], since: Double) -> [Int] {
            var onsets = NoteOnsets(); var frames: [PolyphonicFrame] = []
            for i in 0..<40 {
                let f = i < 25 ? frame(before, level: before.isEmpty ? 0.001 : 0.05) : frame(chord, level: 0.1)
                onsets.process(f, time: Double(i) * 0.02); frames.append(f)
            }
            return ChordRecognizer.struck(Array(frames.suffix(12)), onsets: onsets, since: since, tones: tones)
        }
        let db: [(Int, Float)] = [(49, 1), (56, 0.8), (61, 0.7), (65, 0.6), (68, 0.95)]
        XCTAssertTrue(run([], db, since: 0.4).contains(68))
        XCTAssertFalse(run([(68, 1)], db.map { $0.0 == 68 ? (68, 0.7) : $0 }, since: 0.4).contains(68))
        XCTAssertFalse(run([], [(49, 1), (68, 0.95)], since: 0.4).contains(68))
        XCTAssertFalse(ChordRecognizer.loudOvertoneStrings([frame([(49, 1), (56, 0.8), (61, 0.7), (68, 0.6)])], tones: tones).contains(68))
    }
}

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
