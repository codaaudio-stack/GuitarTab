import XCTest
@testable import GuitarKit

final class LearnTests: XCTestCase {
    func testDeckFollowsTheSlider() {
        func tierShares(_ level: Double) -> [ChordTier: Double] {
            var deck = LearnDeck(level: level, seed: 7)
            var counts: [ChordTier: Int] = [:]
            var previous: Chord?
            for _ in 0..<4000 {
                let c = deck.next(after: previous)
                XCTAssertNotEqual(c.id, previous?.id)
                previous = c
                counts[c.type.tier, default: 0] += 1
            }
            return counts.mapValues { Double($0) / 4000 }
        }
        let basic = tierShares(0), middle = tierShares(0.5), advanced = tierShares(1)
        print("level 0: \(basic)\nlevel 0.5: \(middle)\nlevel 1: \(advanced)")
        XCTAssertGreaterThan(basic[.basic] ?? 0, 0.8)
        XCTAssertGreaterThan((advanced[.advanced] ?? 0) + (advanced[.exotic] ?? 0), 0.8)
        XCTAssertGreaterThan(middle[.intermediate] ?? 0, 0.25)
        XCTAssertGreaterThan(middle[.advanced] ?? 0, 0.25)
    }

    func testEveryTypeCanComeUpAtSomeLevel() {
        var seen = Set<String>()
        for level in stride(from: 0.0, through: 1.0, by: 0.25) {
            var deck = LearnDeck(level: level, seed: UInt64(level * 100) + 1)
            for _ in 0..<3000 { seen.insert(deck.next().type.id) }
        }
        XCTAssertEqual(seen.count, ChordType.all.count, "missing: \(Set(ChordType.all.map(\.id)).subtracting(seen))")
    }

    func testSlashChordsOnlyAtTheAdvancedEnd() {
        var low = LearnDeck(level: 0.3, seed: 3), high = LearnDeck(level: 1, seed: 3)
        XCTAssertEqual((0..<1000).filter { _ in low.next().bass != nil }.count, 0)
        let slash = (0..<1000).filter { _ in high.next().bass != nil }.count
        XCTAssertGreaterThan(slash, 100)
    }

    /// Strums a voicing through the synth and the analyzer and feeds the tracker.
    func track(_ played: Chord, target: Chord, holdoff: Double = 0.3) -> ChordTargetTracker.State {
        let sr = 48000.0
        let voicing = VoicingGenerator.voicings(for: played, tuning: .standard)[0]
        var synth = GuitarSynth(sampleRate: sr)
        let notes = GuitarSynth.strum(midiNotes: voicing.midiNotes(in: .standard), at: 0.5)
        let audio = synth.render(notes, duration: 1.6)
        let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: 40)
        analyzer.pitchEnabled = false
        let tracker = ChordTargetTracker()
        tracker.holdoff = holdoff
        tracker.setTarget(target, lowestNote: 40)
        for event in analyzer.process(audio) {
            if case let .chord(frame, t) = event { tracker.process(frame, time: t) }
        }
        return tracker.read()
    }

    func testTrackerAcceptsTheRightChordOnly() {
        let d = Chord(root: PitchClass(2), type: .named("maj"))
        let dmaj7 = Chord(root: PitchClass(2), type: .named("maj7"))
        let g = Chord(root: PitchClass(7), type: .named("maj"))
        let dm = Chord(root: PitchClass(2), type: .named("m"))
        let e = Chord(root: PitchClass(4), type: .named("maj"))
        let right = track(d, target: d)
        XCTAssertTrue(right.matched)
        print("D took \(right.secondsToMatch ?? -1) s")
        XCTAssertLessThan(right.secondsToMatch ?? 9, 0.9)
        for wrong in [dmaj7, dm, e] {
            let s = track(d, target: wrong)
            XCTAssertFalse(s.matched, "played D, accepted \(wrong.symbol)")
            print("played D for \(wrong.symbol): missing \(s.missing) extra \(s.extra)")
        }
        let wrongChord = track(e, target: d)
        XCTAssertFalse(wrongChord.matched)
        XCTAssertFalse(wrongChord.extra.isEmpty && wrongChord.missing.isEmpty)
    }

    func testHoldoffIgnoresTheChordStillRinging() {
        // The chord is already sounding when the target is set; with a long hold-off the strum
        // at 0.5 s is inside it, and the tracker waits.
        let d = Chord(root: PitchClass(2), type: .named("maj"))
        XCTAssertFalse(track(d, target: d, holdoff: 1.8).matched)
    }

    func testChordLeftRingingIsNotAccepted() {
        // D strummed at 0.5 s; the target only appears at 0.9 s while it rings, and the
        // player strums again at 2 s. Only the new strum counts.
        let sr = 48000.0
        let d = Chord(root: PitchClass(2), type: .named("maj"))
        let midis = VoicingGenerator.voicings(for: d, tuning: .standard)[0].midiNotes(in: .standard)
        let synth = GuitarSynth(sampleRate: sr)
        let audio = synth.render(GuitarSynth.strum(midiNotes: midis, at: 0.5) + GuitarSynth.strum(midiNotes: midis, at: 2.0), duration: 3)
        let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: 40)
        analyzer.pitchEnabled = false
        let tracker = ChordTargetTracker()
        tracker.holdoff = 0.1
        var acceptedAt: Double?
        for event in analyzer.process(audio) {
            guard case let .chord(frame, t) = event else { continue }
            if t < 0.9 { continue }
            if tracker.read().target == nil { tracker.setTarget(d, lowestNote: 40) }
            tracker.process(frame, time: t)
            if acceptedAt == nil, tracker.read().matched { acceptedAt = t }
        }
        print("ringing chord accepted at \(acceptedAt ?? -1)")
        XCTAssertGreaterThan(acceptedAt ?? 0, 2.0)
        XCTAssertLessThan(acceptedAt ?? 9, 2.5)
    }

    /// The same open chord strummed over and over, each strum while the last still rings, with
    /// the checker listening afresh before each one, as the Chords page does.
    func testRestrummedOpenChordsAreAccepted() {
        let sr = 48000.0, gap = 0.5
        for (root, shape) in [(4, "0-2-2-0-0-0"), (2, "x-x-0-2-3-1"), (9, "x-0-2-2-1-0")] {
            let chord = Chord(root: PitchClass(root), type: .named("m")), midis = parseShape(shape)
            var hits = 0
            for pick in [0.13, 0.2] {
                var synth = GuitarSynth(sampleRate: sr)
                synth.pickPosition = pick
                let times = (0..<5).map { 0.6 + Double($0) * gap }
                let audio = synth.render(times.flatMap { GuitarSynth.strum(midiNotes: midis, at: $0) }, duration: 0.6 + 5 * gap)
                let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: 40)
                analyzer.pitchEnabled = false
                let frames = analyzer.process(audio).compactMap { e -> (PolyphonicFrame, Double)? in
                    if case let .chord(f, t) = e { return (f, t) } else { return nil }
                }
                for start in times {
                    let tracker = ChordTargetTracker()
                    tracker.setTarget(chord, shape: midis, lowestNote: 40)
                    for (f, t) in frames where t > start - 0.35 && t < start + gap - 0.05 { tracker.process(f, time: t) }
                    if tracker.read().matched { hits += 1 }
                }
            }
            print("RESTRUM \(chord.symbol): \(hits)/10")
            XCTAssertGreaterThanOrEqual(hits, 9, "\(chord.symbol) \(shape)")
        }
    }

    func testShapeAwareCheckForgivesOvertonesNotWrongChords() {
        // Gmaj9 in 3 0 0 0 0 2: the open A string's overtones (E4, C#6) must not count against it.
        let shape = parseShape("3-0-0-0-0-2")
        XCTAssertEqual(shape, [43, 45, 50, 55, 59, 66])
        let gmaj9 = Chord(root: PitchClass(7), type: .named("maj9"))
        func note(_ m: Int, _ s: Float) -> DetectedNote {
            DetectedNote(midi: m, frequency: 440 * pow(2, Double(m - 69) / 12), strength: s, cents: 0)
        }
        let frame = PolyphonicFrame(notes: [note(43, 0.4), note(50, 0.6), note(55, 0.8), note(59, 1), note(64, 0.5),
                                            note(66, 0.2), note(57, 0.15), note(85, 0.4)], level: 0.05, onset: 0)
        XCTAssertTrue(ChordRecognizer.check(frame, against: gmaj9, shape: shape).isMatch)
        XCTAssertFalse(ChordRecognizer.check(frame, against: gmaj9).isMatch)
        // A real wrong note (F, not an overtone of any string) still fails.
        var wrong = frame
        wrong.notes.append(note(53, 0.7))
        XCTAssertFalse(ChordRecognizer.check(wrong, against: gmaj9, shape: shape).isMatch)
    }

    /// Plays a shape and tracks a target in a (possibly different) shown shape.
    func trackShape(played: String, target: Chord, shown: String) -> Bool {
        let sr = 48000.0
        let synth = GuitarSynth(sampleRate: sr)
        let audio = synth.render(GuitarSynth.strum(midiNotes: parseShape(played), at: 0.5), duration: 1.8)
        let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: 40)
        analyzer.pitchEnabled = false
        let tracker = ChordTargetTracker()
        tracker.setTarget(target, shape: parseShape(shown), lowestNote: 40)
        for e in analyzer.process(audio) { if case let .chord(f, t) = e { tracker.process(f, time: t) } }
        return tracker.read().matched
    }

    func testShapeAwareTrackingOnDenseVoicings() {
        let gmaj9 = Chord(root: PitchClass(7), type: .named("maj9"))
        let am9 = Chord(root: PitchClass(9), type: .named("m9"))
        let dmaj7 = Chord(root: PitchClass(2), type: .named("maj7"))
        // The shapes the plain check missed in the synthetic test.
        for shape in ["3-0-0-0-0-2", "3-0-0-2-0-2", "3-2-0-2-0-2", "3-2-4-2-3-2"] {
            XCTAssertTrue(trackShape(played: shape, target: gmaj9, shown: shape), "Gmaj9 \(shape)")
        }
        for shape in ["5-7-5-5-5-7", "x-0-2-4-1-3", "x-0-5-5-0-3"] {
            XCTAssertTrue(trackShape(played: shape, target: am9, shown: shape), "Am9 \(shape)")
        }
        // Wrong chords must still fail: G for Gmaj9, Am for Am9, D for Dmaj7.
        XCTAssertFalse(trackShape(played: "3-2-0-0-0-3", target: gmaj9, shown: "3-0-0-0-0-2"))
        XCTAssertFalse(trackShape(played: "3-2-0-0-3-3", target: gmaj9, shown: "3-2-0-2-0-2"))
        XCTAssertFalse(trackShape(played: "5-7-7-5-5-5", target: am9, shown: "5-7-5-5-5-7"))
        XCTAssertFalse(trackShape(played: "x-x-0-2-3-2", target: dmaj7, shown: "x-x-0-2-2-2"))
        // An open low E left ringing under an A is a chord tone, not a wrong string.
        XCTAssertTrue(trackShape(played: "0-0-2-2-2-0", target: Chord(root: PitchClass(9), type: .named("maj")), shown: "x-0-2-2-2-0"))
        // And the other way round: a Gmaj9 strummed must not pass for its neighbours.
        let gmaj7 = Chord(root: PitchClass(7), type: .named("maj7"))
        let g6 = Chord(root: PitchClass(7), type: .named("6"))
        let em9 = Chord(root: PitchClass(4), type: .named("m9"))
        let g = Chord(root: PitchClass(7), type: .named("maj"))
        for (target, shown) in [(g, "3-2-0-0-0-3"), (gmaj7, "3-x-4-4-3-x"), (g6, "3-x-2-4-3-x"), (em9, "0-2-0-0-0-2")] {
            XCTAssertFalse(trackShape(played: "3-0-0-0-0-2", target: target, shown: shown), "Gmaj9 taken for \(target.symbol) \(shown)")
        }
    }

    func testShapesSpreadUpTheNeckWithTheSlider() {
        let voicings = VoicingGenerator.voicings(for: Chord(root: PitchClass(1), type: .named("m")), tuning: .standard)
        func regions(_ level: Double) -> [Int: Int] {
            var deck = LearnDeck(level: level, seed: 11)
            var counts: [Int: Int] = [:]
            for _ in 0..<400 { counts[min(3, max(0, voicings[deck.voicingIndex(for: voicings)].baseFret - 1) / 4), default: 0] += 1 }
            return counts
        }
        let basic = regions(0), advanced = regions(1)
        print("C#m shape regions: basic \(basic) advanced \(advanced)")
        XCTAssertGreaterThan(Double(basic[0] ?? 0) / 400, 0.9)
        XCTAssertGreaterThanOrEqual(advanced.count, 3)
        XCTAssertLessThan(Double(advanced[0] ?? 0) / 400, 0.4)
    }

    func testParseChord() {
        XCTAssertEqual(parseChord("C#m7")?.symbol, "C#m7")
        XCTAssertEqual(parseChord("Dmaj7")?.type.id, "maj7")
        XCTAssertEqual(parseChord("G/B")?.bassPitch, PitchClass(11))
        XCTAssertEqual(parseChord("E")?.type.id, "maj")
    }
}

final class ImproviseTests: XCTestCase {
    func chord(_ s: String) -> Chord { parseChord(s)! }

    func testInversionsAreFiveSlashChordsWithSmoothBass() {
        let c = Chord(root: PitchClass(0), type: .named("maj"))
        let g = Chord(root: PitchClass(7), type: .named("maj"))
        for v in 0..<4 {
            let r = Improviser.suggest(after: c, history: [g, c], variation: v)
            let inv = Improviser.inversions(after: c, history: [g, c], variation: v, excluding: r.basic + r.advanced)
            print("[INV", v, inv.map { "\($0.chord.symbol) \($0.numeral) – \($0.reason)" })
            XCTAssertEqual(inv.count, 5)
            XCTAssertEqual(Set(inv.map(\.chord.id)).count, 5)
            XCTAssertTrue(inv.allSatisfy { $0.chord.bassPitch != $0.chord.root.pitchClass })
            
            // Nothing shown twice in another bass, or with the same notes; no advanced idea
            // inside a basic one or the other way round.
            let all = r.basic + r.advanced + inv
            for i in all.indices { for j in all.indices where j > i {
                let a = all[i].chord, b = all[j].chord
                XCTAssertFalse(a.root.pitchClass == b.root.pitchClass && a.type.id == b.type.id, "\(a.symbol) vs \(b.symbol)")
                XCTAssertNotEqual(a.pitchClasses, b.pitchClasses, "\(a.symbol) vs \(b.symbol)")
            } }
            for a in r.basic { for b in r.advanced { XCTAssertFalse(Improviser.tooClose(a.chord, b.chord), "\(a.chord.symbol) vs \(b.chord.symbol)") } }
        }
    }

    func testRecentChordsDontComeStraightBack() {
        let g = Chord(root: PitchClass(7), type: .named("maj")), am = Chord(root: PitchClass(9), type: .named("m"))
        let c = Chord(root: PitchClass(0), type: .named("maj"))
        for v in 0..<6 {
            let s = Improviser.suggest(after: am, history: [g, am], variation: v)
            XCTAssertEqual(s.basic.count, 5); XCTAssertEqual(s.advanced.count, 5)
            XCTAssertFalse((s.basic + s.advanced).contains { $0.chord.root.pitchClass == g.root.pitchClass && $0.chord.type.id == "maj" }, "no G right after G, Am")
        }
        // One more chord later, G may return.
        let later = Improviser.suggest(after: c, history: [g, am, c])
        XCTAssertTrue((later.basic + later.advanced).contains { $0.chord.root.pitchClass == g.root.pitchClass })
    }

    func testKeyGuess() {
        XCTAssertEqual(Improviser.guessKey([chord("C"), chord("F"), chord("G")])?.description, "C major")
        XCTAssertEqual(Improviser.guessKey([chord("Am"), chord("Dm"), chord("E")])?.description, "A minor")
        XCTAssertEqual(Improviser.guessKey([chord("G"), chord("D"), chord("Em"), chord("C")])?.description, "G major")
        XCTAssertEqual(Improviser.guessKey([chord("Em")])?.description, "E minor")
    }

    func testSuggestionsAreFiveAndFiveAndMakeSense() {
        for (history, key) in [(["C", "Am", "F", "G"], "C major"), (["Am", "Dm", "E"], "A minor"), (["D"], "D major"), (["Bb", "F", "Gm"], "Bb major")] {
            let h = history.map(chord)
            let s = Improviser.suggest(after: h.last!, history: h)
            print("\(history) in \(s.key): basic \(s.basic.map { "\($0.chord.prettySymbol) \($0.numeral)" }) advanced \(s.advanced.map { "\($0.chord.prettySymbol) \($0.numeral) (\($0.reason))" })")
            XCTAssertEqual(s.key.description.replacingOccurrences(of: "♭", with: "b"), key)
            XCTAssertEqual(s.basic.count, 5)
            XCTAssertEqual(s.advanced.count, 5)
            let all = s.basic + s.advanced
            XCTAssertEqual(Set(all.map { $0.chord.id }).count, 10, "no repeats")
            for b in s.basic { XCTAssertTrue(b.chord.pitchClasses.isSubset(of: s.key.scale.union([s.key.tonic + 11])), "\(b.chord) is in the key") }
        }
        // After G in C, going home is the first basic idea.
        let g = Improviser.suggest(after: chord("G"), history: [chord("C"), chord("F"), chord("G")])
        XCTAssertEqual(g.basic.first?.chord.prettySymbol, "C")
        // Variation changes the advanced ideas.
        let v0 = Improviser.suggest(after: chord("C"), history: [chord("C")], variation: 0).advanced.map(\.chord.id)
        let v1 = Improviser.suggest(after: chord("C"), history: [chord("C")], variation: 1).advanced.map(\.chord.id)
        XCTAssertNotEqual(v0, v1)
    }

    func testFollowerNamesEachStrum() {
        let sr = 48000.0
        let synth = GuitarSynth(sampleRate: sr)
        let shapes = ["x-3-2-0-1-0", "3-2-0-0-0-3", "x-0-2-2-1-0", "x-x-0-2-3-2"]
        var notes: [GuitarSynth.Note] = []
        for (i, s) in shapes.enumerated() { notes += GuitarSynth.strum(midiNotes: parseShape(s), at: 0.4 + Double(i) * 1.4) }
        let audio = synth.render(notes, duration: 0.4 + Double(shapes.count) * 1.4 + 0.5)
        let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: 40)
        analyzer.pitchEnabled = false
        let follower = ChordFollower()
        var heard: [String] = []
        var seq = 0
        for e in analyzer.process(audio) {
            guard case let .chord(f, t) = e else { continue }
            follower.process(f, time: t)
            let s = follower.read()
            if s.sequence != seq { seq = s.sequence; heard.append(s.chord!.prettySymbol + String(format: "@%.2f", s.time)) }
        }
        print("follower heard: \(heard)")
        XCTAssertEqual(heard.map { String($0.split(separator: "@")[0]) }, ["C", "G", "Am", "D"])
    }
}
