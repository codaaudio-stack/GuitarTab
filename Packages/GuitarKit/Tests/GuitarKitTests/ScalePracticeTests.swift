import XCTest
@testable import GuitarKit

final class ScalePathTests: XCTestCase {
    func testPathPlaysEveryPitchInTheRangeOnceGoingUp() {
        for tuning in [Tuning.standard, .openG, .dadgad, .sevenStringStandard] {
            for type in ScaleType.all {
                for frets in [0...3, 5...8, 3...12, 0...24] {
                    let scale = Scale(root: PitchClass(9), type: type)
                    let path = scale.path(in: frets, tuning: tuning)
                    let pitches = path.map { tuning.midiNote(string: $0.string, fret: $0.fret) }
                    let all = Set(scale.positions(in: frets, tuning: tuning).map { tuning.midiNote(string: $0.string, fret: $0.fret) })
                    XCTAssertEqual(pitches, all.sorted(), "\(type.id) \(frets) \(tuning.id)")
                    XCTAssertTrue(path.allSatisfy { frets.contains($0.fret) })
                    XCTAssertTrue(zip(path, path.dropFirst()).allSatisfy { $0.string <= $1.string },
                                  "never goes back to a lower string: \(type.id) \(frets) \(tuning.id)")
                }
            }
        }
    }

    func testPositionBoxIsTheUsualOne() {
        let scale = Scale(root: PitchClass(9), type: .named("minorPent"))
        let frets = scale.path(in: 5...8, tuning: .standard).map { "\($0.string):\($0.fret)" }
        XCTAssertEqual(frets, ["0:5", "0:8", "1:5", "1:7", "2:5", "2:7", "3:5", "3:7", "4:5", "4:8", "5:5", "5:8"])
    }

    func testPathStaysPlayableInWideRanges() {
        for id in ["major", "majorPent", "harmonicMinor", "blues"] {
            let path = Scale(root: PitchClass(0), type: .named(id)).path(in: 3...12, tuning: .standard)
            for notes in Dictionary(grouping: path, by: \.string).values {
                XCTAssertLessThanOrEqual(notes.count, 4, id)
            }
            print(id, path.map { "\($0.string):\($0.fret)" }.joined(separator: " "))
        }
    }

    func testReadableSpelling() {
        XCTAssertEqual(Scale.readable(root: PitchClass(8), type: .named("major"), style: .sharps).root.description, "Ab")
        XCTAssertEqual(Scale.readable(root: PitchClass(6), type: .named("major"), style: .sharps).root.description, "F#")
        XCTAssertEqual(Scale.readable(root: PitchClass(6), type: .named("major"), style: .flats).root.description, "Gb")
        XCTAssertEqual(Scale.readable(root: PitchClass(1), type: .named("minor"), style: .flats).root.description, "C#")
    }
}

final class RangeWalkerTests: XCTestCase {
    private func walk(_ order: RangeOrder, from range: ClosedRange<Int>, steps: Int) -> [ClosedRange<Int>] {
        var w = RangeWalker(range: range, order: order, lastFret: 17, seed: 4)
        return (0..<steps).map { _ in w.advance(); return w.range }
    }

    func testDownThenUp() {
        XCTAssertEqual(walk(.downThenUp, from: 5...8, steps: 9),
                       [2...5, 0...3, 2...5, 5...8, 8...11, 11...14, 14...17, 11...14, 8...11])
    }

    func testUpThenDown() {
        XCTAssertEqual(walk(.upThenDown, from: 8...11, steps: 7),
                       [11...14, 14...17, 11...14, 8...11, 5...8, 2...5, 0...3])
    }

    func testStartingAtAnEndTurnsAround() {
        XCTAssertEqual(walk(.downThenUp, from: 0...4, steps: 1), [4...8])
        XCTAssertEqual(walk(.upThenDown, from: 13...17, steps: 1), [9...13])
        XCTAssertEqual(walk(.downThenUp, from: 0...17, steps: 1), [0...17])
    }

    func testRandomNeverRepeatsAndReachesEveryWindow() {
        let seen = [5...8] + walk(.random, from: 5...8, steps: 200)
        XCTAssertTrue(zip(seen, seen.dropFirst()).allSatisfy { $0 != $1 })
        XCTAssertEqual(Set(seen.map(\.lowerBound)), [0, 2, 5, 8, 11, 14])
    }

    func testManualMovesAndShorterNeck() {
        var w = RangeWalker(range: 14...17, order: .downThenUp, lastFret: 17)
        XCTAssertFalse(w.canMoveUp)
        w.move(up: true)
        XCTAssertEqual(w.range, 14...17)
        w.move(up: false)
        XCTAssertEqual(w.range, 11...14)
        w.setLastFret(12)
        XCTAssertEqual(w.range, 9...12)
    }

    func testDragging() {
        let low = RangeDrag(range: 5...9, at: 5, lastFret: 17)
        XCTAssertEqual(low.range(at: 2), 2...9)
        XCTAssertEqual(low.range(at: 12), 6...9, "stays a hand wide")
        XCTAssertEqual(RangeDrag(range: 5...9, at: 14, lastFret: 17).range(at: 14), 5...14, "a click outside stretches to it")
        let slide = RangeDrag(range: 5...9, at: 7, lastFret: 17)
        XCTAssertEqual(slide.range(at: 0), 0...4)
        XCTAssertEqual(slide.range(at: 17), 13...17)
    }
}

final class ScaleTrackerTests: XCTestCase {
    private let scale = Scale(root: PitchClass(9), type: .named("minorPent"))
    private func pitches(_ frets: ClosedRange<Int>, _ scale: Scale, _ tuning: Tuning = .standard) -> Set<Int> {
        Set(scale.positions(in: frets, tuning: tuning).map { tuning.midiNote(string: $0.string, fret: $0.fret) })
    }

    private func feed(_ t: ScaleTracker, _ note: Int?, level: Float = 0.1, from: Double, for length: Double) {
        for i in 0..<Int(length / 0.005) { t.process(note: note, level: level, time: from + Double(i) * 0.005) }
    }

    func testAnyOrderCompletes() {
        let t = ScaleTracker()
        let notes = pitches(5...8, scale)
        t.setTarget(pitches: notes, scale: scale.pitchClasses)
        for (i, n) in notes.shuffled().enumerated() {
            XCTAssertFalse(t.read().complete)
            feed(t, n, from: Double(i) * 0.1, for: 0.1)
        }
        XCTAssertTrue(t.read().complete)
        XCTAssertEqual(t.read().mistakes, 0)
    }

    func testWrongAndOutsideNotes() {
        let t = ScaleTracker()
        t.setTarget(pitches: pitches(5...8, scale), scale: scale.pitchClasses)
        feed(t, 46, from: 0, for: 0.05)
        XCTAssertNil(t.read().wrong, "a passing note isn't wrong yet")
        feed(t, 46, from: 0.05, for: 0.5)
        XCTAssertEqual(t.read().wrong, 46)
        XCTAssertEqual(t.read().mistakes, 1, "one held note is one mistake")
        feed(t, 40, from: 0.6, for: 0.3)
        XCTAssertEqual(t.read().outside, 40)
        XCTAssertEqual(t.read().mistakes, 1)
        XCTAssertTrue(t.read().played.isEmpty)
    }

    func testRingingNoteCountsOnlyWhenPickedAgain() {
        let t = ScaleTracker()
        feed(t, 45, level: 0.1, from: 0, for: 0.3)
        t.setTarget(pitches: pitches(5...8, scale), scale: scale.pitchClasses)
        feed(t, 45, level: 0.05, from: 0.3, for: 1)
        XCTAssertTrue(t.read().played.isEmpty)
        feed(t, 45, level: 0.2, from: 1.3, for: 0.2)
        XCTAssertEqual(t.read().played, [45])
    }

    /// Whole runs through the real detectors: what the screen would show for a player.
    func testSynthesizedRuns() {
        for (rate, spacing) in [(44100.0, 0.3), (48000.0, 0.15), (48000.0, 0.1)] {
            for (id, frets) in [("minorPent", 5...8), ("major", 7...11), ("harmonicMinor", 0...4)] {
                let scale = Scale(root: PitchClass(9), type: .named(id))
                let target = pitches(frets, scale)
                let run = target.sorted()
                let length = 0.2 + spacing * Double(run.count) + 0.3
                var mix = [Float](repeating: 0, count: Int(length * rate))
                var synth = GuitarSynth(sampleRate: rate)
                for (i, n) in run.enumerated() {
                    synth.seed = UInt64(i + 1)
                    let start = 0.2 + spacing * Double(i)
                    let one = synth.render([.init(midi: Double(n), start: 0)], duration: length - start)
                    // Lifting the finger damps the note soon after the next one is picked.
                    for (j, s) in one.enumerated() {
                        let after = Double(j) / rate - spacing
                        mix[Int(start * rate) + min(j, mix.count - Int(start * rate) - 1)] += s * Float(after < 0 ? 1 : exp(-after / 0.03))
                    }
                }
                let analyzer = AudioAnalyzer(sampleRate: rate, lowestNote: 40)
                var stabilizer = NoteStabilizer()
                let tracker = ScaleTracker()
                tracker.setTarget(pitches: target, scale: scale.pitchClasses)
                var early: [String] = []
                for case let .pitch(reading, time) in analyzer.process(mix) {
                    let before = tracker.read().played
                    tracker.process(note: stabilizer.update(reading), level: reading?.level ?? 0, time: time)
                    // A note must not light up before it is picked.
                    for n in tracker.read().played.subtracting(before) where time < 0.2 + spacing * Double(run.firstIndex(of: n)!) {
                        early.append("\(n) at \(time)")
                    }
                }
                let s = tracker.read()
                print("\(id) \(frets) every \(spacing)s: \(s.played.count)/\(target.count), mistakes \(s.mistakes), early \(early), missing \(target.subtracting(s.played).sorted())")
                XCTAssertTrue(s.complete, "\(id) \(frets)")
                XCTAssertEqual(s.mistakes, 0, "\(id) \(frets)")
                XCTAssertEqual(early, [], "\(id) \(frets)")
            }
        }
    }
}
