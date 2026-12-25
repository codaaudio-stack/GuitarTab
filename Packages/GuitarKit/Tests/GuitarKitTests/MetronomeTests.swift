import XCTest
@testable import GuitarKit

final class MetronomeTests: XCTestCase {
    private let rate = 48000.0

    private func voice(_ tempo: Double, beats: Int = 4, subdivision: Int = 1, volume: Double = 1) -> MetronomeVoice {
        let v = MetronomeVoice(sampleRate: rate)
        v.tempo = tempo; v.beats = beats; v.subdivision = subdivision; v.volume = volume
        return v
    }

    /// Renders in odd-sized pieces, as a sound card would ask for it.
    private func render(_ v: MetronomeVoice, seconds: Double) -> [Float] {
        var out = [Float](repeating: 9, count: Int(seconds * rate))
        out.withUnsafeMutableBufferPointer { b in
            var at = 0
            while at < b.count { let n = min(371, b.count - at); v.render(into: b.baseAddress! + at, count: n); at += n }
        }
        return out
    }

    /// Where each click starts, and its peak.
    private func clicks(_ s: [Float]) -> [(at: Int, peak: Float)] {
        var found: [(at: Int, peak: Float)] = [], i = 0
        while i < s.count {
            if s[i] != 0 {
                let end = min(i + Int(0.03 * rate), s.count)
                found.append((i, s[i..<end].reduce(0) { max($0, abs($1)) }))
                i = end
            } else { i += 1 }
        }
        return found
    }

    func testClicksAreEvenAndDoNotDrift() {
        let c = clicks(render(voice(137), seconds: 60))
        XCTAssertEqual(c.count, 137)
        for (i, click) in c.enumerated() { XCTAssertEqual(Double(click.at), Double(i) * rate * 60 / 137, accuracy: 3) }
    }

    func testAccentAndInBetweenClicks() {
        let c = clicks(render(voice(120, beats: 3, subdivision: 2), seconds: 3)).map(\.peak)
        XCTAssertEqual(c.count, 12)
        XCTAssertGreaterThan(c[0], c[2] * 1.2)
        XCTAssertGreaterThan(c[2], c[1] * 1.5)
        XCTAssertEqual(c[6], c[0], accuracy: 0.01, "the bar starts again after three beats")
        let one = clicks(render(voice(120, beats: 1), seconds: 2)).map(\.peak)
        XCTAssertEqual(one.max()!, one.min()!, accuracy: 0.01, "no accent in a bar of one")
    }

    func testChangesWhilePlaying() {
        let v = voice(60)
        XCTAssertEqual(clicks(render(v, seconds: 1.9)).count, 2)
        XCTAssertEqual(v.currentBeat, 1)
        v.tempo = 240; v.beats = 2; v.subdivision = 4
        XCTAssertTrue((31...33).contains(clicks(render(v, seconds: 2)).count))
        XCTAssertTrue((0..<2).contains(v.currentBeat))
        v.volume = 0
        XCTAssertTrue(render(v, seconds: 1).allSatisfy { $0 == 0 })
        v.tempo = 9999
        XCTAssertEqual(v.tempo, 250)
        v.beats = 3
        let other = MetronomeVoice(sampleRate: 44100, settingsOf: v)
        XCTAssertEqual([other.tempo, Double(other.beats), Double(other.subdivision), other.volume], [250, 3, 4, 0])
        XCTAssertEqual(other.currentBeat, -1)
    }

    func testTapTempo() {
        var tap = TapTempo()
        XCTAssertNil(tap.tap(at: 10))
        XCTAssertEqual(tap.tap(at: 10.5), 120)
        XCTAssertEqual(tap.tap(at: 11.01), 119)
        XCTAssertNil(tap.tap(at: 20), "a pause starts over")
        XCTAssertEqual(tap.tap(at: 20.01), 250)
    }

    /// Plays audio into the Scales checker for A minor pentatonic at fret 5, as the app does.
    private func listen(_ s: [Float]) -> (notes: Set<Int>, state: ScaleTracker.State) {
        let scale = Scale(root: PitchClass(9), type: .named("minorPent"))
        let path = scale.path(in: 5...8, tuning: .standard)
        let tracker = ScaleTracker()
        tracker.setTarget(pitches: Set(path.map { Tuning.standard.midiNote(string: $0.string, fret: $0.fret) }), scale: scale.pitchClasses)
        let analyzer = AudioAnalyzer(sampleRate: rate, lowestNote: 40)
        analyzer.pitch.minimumLevel = 0.001
        var stabilizer = NoteStabilizer(), notes: Set<Int> = []
        for event in analyzer.process(s) {
            guard case let .pitch(reading, time) = event else { continue }
            let note = stabilizer.update(reading)
            if let note { notes.insert(note) }
            tracker.process(note: note, level: reading?.level ?? 0, time: time)
        }
        return (notes, tracker.read())
    }

    /// The built-in mic hears the speakers: clicks alone must never read as a note.
    func testClicksAreNeverHeardAsNotes() {
        for (tempo, parts) in [(60.0, 1), (90, 1), (120, 2), (180, 1), (250, 1), (120, 4), (250, 4)] {
            for level in [Float(0.02), 0.2, 0.9] {
                let heard = listen(render(voice(tempo, subdivision: parts), seconds: 6).map { $0 * level })
                XCTAssertEqual(heard.notes, [], "\(tempo) × \(parts) at \(level)")
            }
        }
    }

    /// And with clicks over the guitar, the same notes light up, with none wrong.
    func testNotesAreStillHeardUnderTheClicks() {
        let notes = [45, 48, 50, 52, 55, 57, 60, 62, 64, 67, 69, 72]
        let synth = GuitarSynth(sampleRate: rate)
        let step = 0.5
        var guitar = [Float](repeating: 0, count: Int(rate * (step * Double(notes.count) + 0.5)))
        for (i, n) in notes.enumerated() {
            let one = synth.render([.init(midi: Double(n), start: 0)], duration: step)
            for j in one.indices { guitar[Int(Double(i) * step * rate) + j] += one[j] * min(1, Float(one.count - j) / 1500) }
        }
        let peak = guitar.reduce(Float(0.001)) { max($0, abs($1)) }
        guitar = guitar.map { $0 / peak * 0.2 }
        let alone = listen(guitar).state
        for (tempo, parts) in [(120.0, 1), (120, 2), (97, 1), (120, 4)] {
            let click = render(voice(tempo, subdivision: parts), seconds: Double(guitar.count) / rate)
            for level in [Float(0.05), 0.2] {
                let state = listen(zip(guitar, click).map { $0 + $1 * level }).state
                XCTAssertEqual(state.played, alone.played, "\(tempo) × \(parts) at \(level)")
                XCTAssertEqual(state.mistakes, 0, "\(tempo) × \(parts) at \(level)")
            }
        }
        XCTAssertGreaterThanOrEqual(alone.played.count, notes.count - 1)
    }
}
