import XCTest
@testable import GuitarKit

/// Signal conditions the detectors must cope with.
enum Rig: String, CaseIterable {
    /// Electric guitar straight into an interface: clean, with a little mains hum and noise.
    case direct
    /// Acoustic guitar on a laptop mic: no low end below ~120 Hz, room reverb and noise.
    case laptopMic
    /// USB guitar cable: cheap converter, more noise, slightly dull.
    case usbCable

    func apply(_ x: [Float], sampleRate: Double, seed: UInt64 = 7) -> [Float] {
        var rng = SplitMix(seed: seed)
        var y = x
        switch self {
        case .direct:
            for i in y.indices {
                let t = Double(i) / sampleRate
                y[i] += Float(0.003 * sin(2 * .pi * 60 * t) + 0.0015 * sin(2 * .pi * 180 * t))
                y[i] += Float((rng.unit() - 0.5) * 0.0006)
            }
        case .laptopMic:
            y = Filters.highPass(y, cutoff: 120, sampleRate: sampleRate)
            y = Filters.highPass(y, cutoff: 120, sampleRate: sampleRate)
            y = Filters.reverb(y, sampleRate: sampleRate, mix: 0.25)
            for i in y.indices { y[i] += Float((rng.unit() - 0.5) * 0.004) }
        case .usbCable:
            y = Filters.lowPass(y, cutoff: 4500, sampleRate: sampleRate)
            for i in y.indices { y[i] += Float((rng.unit() - 0.5) * 0.003) }
        }
        return y
    }
}

enum Filters {
    static func highPass(_ x: [Float], cutoff: Double, sampleRate: Double) -> [Float] {
        let rc = 1 / (2 * .pi * cutoff), dt = 1 / sampleRate, a = Float(rc / (rc + dt))
        var y = [Float](repeating: 0, count: x.count)
        for i in 1..<x.count { y[i] = a * (y[i - 1] + x[i] - x[i - 1]) }
        return y
    }
    static func lowPass(_ x: [Float], cutoff: Double, sampleRate: Double) -> [Float] {
        let rc = 1 / (2 * .pi * cutoff), dt = 1 / sampleRate, a = Float(dt / (rc + dt))
        var y = x
        for i in 1..<x.count { y[i] = y[i - 1] + a * (x[i] - y[i - 1]) }
        return y
    }
    /// A small room: four feedback combs.
    static func reverb(_ x: [Float], sampleRate: Double, mix: Float) -> [Float] {
        let delays = [0.0297, 0.0371, 0.0411, 0.0437].map { Int($0 * sampleRate) }
        var wet = [Float](repeating: 0, count: x.count)
        for d in delays {
            var buf = [Float](repeating: 0, count: x.count)
            for i in x.indices { buf[i] = x[i] + (i >= d ? 0.72 * buf[i - d] : 0) }
            for i in x.indices { wet[i] += buf[i] * 0.25 }
        }
        return x.indices.map { x[$0] * (1 - mix) + wet[$0] * mix }
    }
}

final class DetectionTests: XCTestCase {
    let sr = 48000.0

    func freq(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    // MARK: FFT

    func testFFTRoundTripAndSine() {
        let fft = FFT(size: 1024)
        var re = (0..<1024).map { Float(sin(2 * Double.pi * 10 * Double($0) / 1024)) }
        var im = [Float](repeating: 0, count: 1024)
        let original = re
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.forward(r.baseAddress!, i.baseAddress!) } }
        XCTAssertEqual(im[10], -512, accuracy: 0.01)
        XCTAssertEqual(abs(re[11]), 0, accuracy: 0.01)
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.inverse(r.baseAddress!, i.baseAddress!) } }
        for i in 0..<1024 { XCTAssertEqual(re[i] / 1024, original[i], accuracy: 1e-4) }
    }

    // MARK: Single notes

    /// Every note from a 7-string drop A (A1) to fret 24 on the high E (E6), on every rig,
    /// at 44.1 and 48 kHz: right note every time and tuning-grade accuracy once it rings.
    func testPitchAccuracyAcrossRange() {
        for rate in [48000.0, 44100.0] {
            for rig in Rig.allCases {
                var worst = 0.0, wrongReadings = 0, total = 0
                var worstNote = 0
                for midi in 33...88 {
                    var synth = GuitarSynth(sampleRate: rate)
                    synth.seed = UInt64(midi)
                    let clean = synth.render([.init(midi: Double(midi), start: 0.05)], duration: 0.5)
                    let audio = rig.apply(clean, sampleRate: rate)
                    let analyzer = AudioAnalyzer(sampleRate: rate)
                    analyzer.chordsEnabled = false
                    var cents: [Double] = []
                    // Judge readings while the string still rings clearly above the noise gate.
                    for case let .pitch(reading, time) in analyzer.process(audio)
                    where time > 0.17 && rms(clean, endingAt: time, rate: rate) > 2 * analyzer.pitch.minimumLevel {
                        total += 1
                        guard let reading, reading.nearestNote().midi == midi else { wrongReadings += 1; continue }
                        cents.append(reading.nearestNote().cents)
                    }
                    let median = cents.sorted()[safe: cents.count / 2] ?? 99
                    if abs(median) > worst { worst = abs(median); worstNote = midi }
                }
                let wrongShare = Double(wrongReadings) / Double(total)
                print("pitch \(Int(rate)) \(rig): worst median error \(String(format: "%.2f", worst)) cents (MIDI \(worstNote)), wrong or missing readings \(String(format: "%.2f", wrongShare * 100))%")
                XCTAssertLessThan(worst, 1.5, "\(rig) at \(rate)")
                XCTAssertLessThan(wrongShare, 0.01, "\(rig) at \(rate)")
            }
        }
    }

    /// Time from pick to a steady correct note, starting from silence and when moving
    /// from one note to the next (the old note is damped, as when a new fret is pressed).
    func testPitchLatency() {
        for rig in Rig.allCases {
            var latencies: [(Int, Double)] = []
            var intervals: [Int] = []
            var rng = SplitMix(seed: 3)
            for midi in stride(from: 33, through: 88, by: 1) {
                let previous = midi + [-5, -2, 2, 3, 7, 12][Int(rng.next() % 6)]
                let change = 0.5
                var synth = GuitarSynth(sampleRate: sr)
                synth.seed = UInt64(midi * 7)
                var first = synth.render([.init(midi: Double(previous), start: 0.05)], duration: 1.0)
                for i in first.indices where Double(i) / sr > change {
                    first[i] *= Float(exp(-(Double(i) / sr - change) / 0.004)) // damped by the new fret
                }
                let second = synth.render([.init(midi: Double(midi), start: change)], duration: 1.0)
                let audio = rig.apply(zip(first, second).map { $0 + $1 }, sampleRate: sr)
                // Notes from E2 up are tested in standard tuning; lower ones on a 7-string in drop A.
                let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: min(midi, previous) >= 40 ? 40 : 33)
                analyzer.chordsEnabled = false
                var stabilizer = NoteStabilizer()
                var detectedAt: Double?
                for case let .pitch(reading, time) in analyzer.process(audio) {
                    let note = stabilizer.update(reading)
                    if time > change && detectedAt == nil && note == midi { detectedAt = time - change }
                    if time > change, let d = detectedAt, note != midi, time - change < d + 0.2 {
                        XCTFail("\(rig) MIDI \(midi): note flickered after locking"); break
                    }
                }
                latencies.append((midi, detectedAt ?? 9))
                intervals.append(previous - midi)
            }
            let worst = latencies.max { $0.1 < $1.1 }!
            let mean = latencies.map(\.1).reduce(0, +) / Double(latencies.count)
            let standard = zip(latencies, intervals).map { ($0.0, $0.1, min($0.0.0, $0.0.0 + $0.1) >= 40) }
            let low = standard.filter { !$0.2 }.map(\.0.1).max() ?? 0
            let rest = standard.filter { $0.2 }.map(\.0.1).max() ?? 0
            print("latency detail \(rig): " + zip(latencies, intervals).map { "\($0.0.0)(\($0.1)):\(Int($0.0.1 * 1000))" }.joined(separator: " "))
            print("latency \(rig): mean \(ms(mean)), worst \(ms(worst.1)) (MIDI \(worst.0)); 7-string tuning worst \(ms(low)); standard tuning worst \(ms(rest))")
            XCTAssertLessThan(rest, 0.040, "\(rig)")
            XCTAssertLessThan(low, 0.050, "\(rig)")
        }
    }

    // MARK: Chords

    static let everydayTypes = ["maj", "m", "7", "maj7", "m7", "sus2", "sus4", "5", "dim", "aug", "6", "m6", "add9", "9", "7sus4", "m7b5", "dim7"]

    struct ChordResult {
        var recognized = 0, total = 0, falseAccepts = 0, falseTotal = 0
        var latencies: [Double] = []
        var failures: [String] = []
    }

    /// Strums every root × everyday chord type × first three voicings, then checks each
    /// recording against the right chord (must match within 250 ms and stay matched) and
    /// against near-miss chords (must never match).
    func runChordSuite(rig: Rig, types: [String], voicingsPerChord: Int = 3, upstroke: Bool = false) -> ChordResult {
        var result = ChordResult()
        var rng = SplitMix(seed: 11)
        for typeID in types {
            let type = ChordType.named(typeID)
            for rootValue in 0..<12 {
                let chord = Chord(root: PitchClass(rootValue), type: type)
                let voicings = VoicingGenerator.voicings(for: chord, tuning: .standard).prefix(voicingsPerChord)
                for (vi, voicing) in voicings.enumerated() {
                    let midis = voicing.midiNotes(in: .standard)
                    let detune = midis.map { _ in (rng.unit() - 0.5) * 12 } // ±6 cents per string
                    var synth = GuitarSynth(sampleRate: sr)
                    synth.seed = rng.next()
                    let notes = GuitarSynth.strum(midiNotes: midis, at: 0.1, spread: 0.008 + rng.unit() * 0.02,
                                                  downstroke: !upstroke, velocity: 0.6 + rng.unit() * 0.35, detuneCents: detune)
                    let audio = rig.apply(synth.render(notes, duration: 0.6), sampleRate: sr)
                    let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: 40)
                    analyzer.pitchEnabled = false
                    let frames: [(PolyphonicFrame, Double)] = analyzer.process(audio).compactMap {
                        if case let .chord(f, t) = $0 { return (f, t - 0.1) } else { return nil }
                    }
                    // Right chord: must lock within 250 ms of the strum.
                    var lockedAt: Double?
                    var matcher = ChordMatcher(target: chord)
                    for (frame, t) in frames where t > 0 {
                        if matcher.process(frame) && lockedAt == nil { lockedAt = t }
                    }
                    result.total += 1
                    if let l = lockedAt, l <= 0.25 {
                        result.recognized += 1
                        result.latencies.append(l)
                    } else {
                        let late = frames.first { $0.1 > 0.2 }?.0
                        let check = late.map { ChordRecognizer.check($0, against: chord) }
                        let heard = late?.notes.map { "\(PitchClass($0.midi))\($0.midi / 12 - 1):\(String(format: "%.2f", $0.strength))" }.joined(separator: " ") ?? "-"
                        result.failures.append("\(chord.symbol) v\(vi) \(voicing.spacedShape) missing \(check?.missing.map(\.description) ?? []) extra \(check?.extra.map(\.description) ?? []) heard [\(heard)]")
                    }
                    // Near misses: parallel major/minor, the chord a semitone and a tone up,
                    // and the triad with an extra 7th that wasn't played.
                    var wrong: [Chord] = [
                        Chord(root: PitchClass(rootValue + 1), type: type),
                        Chord(root: PitchClass(rootValue + 2), type: type),
                    ]
                    if typeID == "maj" { wrong += [Chord(root: PitchClass(rootValue), type: .named("m")), Chord(root: PitchClass(rootValue), type: .named("7"))] }
                    if typeID == "m" { wrong += [Chord(root: PitchClass(rootValue), type: .named("maj")), Chord(root: PitchClass(rootValue), type: .named("m7"))] }
                    if typeID == "7" { wrong.append(Chord(root: PitchClass(rootValue), type: .named("maj7"))) }
                    if typeID == "maj7" { wrong.append(Chord(root: PitchClass(rootValue), type: .named("7"))) }
                    for w in wrong {
                        result.falseTotal += 1
                        var matcher = ChordMatcher(target: w)
                        var accepted = false
                        for (frame, t) in frames where t > 0 { if matcher.process(frame) { accepted = true } }
                        if accepted {
                            result.falseAccepts += 1
                            result.failures.append("FALSE ACCEPT \(w.symbol) for \(chord.symbol) \(voicing.spacedShape)")
                        }
                    }
                }
            }
        }
        return result
    }

    func report(_ name: String, _ r: ChordResult) -> Double {
        let rate = Double(r.recognized) / Double(r.total)
        let sorted = r.latencies.sorted()
        let median = sorted[safe: sorted.count / 2] ?? 0
        let p95 = sorted[safe: Int(Double(sorted.count) * 0.95)] ?? 0
        print("chords \(name): recognized \(r.recognized)/\(r.total) (\(String(format: "%.1f", rate * 100))%), median \(ms(median)), p95 \(ms(p95)); false accepts \(r.falseAccepts)/\(r.falseTotal)")
        for f in r.failures.prefix(25) { print("   " + f) }
        return rate
    }

    func testChordRecognitionDirect() {
        let r = runChordSuite(rig: .direct, types: Self.everydayTypes)
        XCTAssertGreaterThanOrEqual(report("direct", r), 0.95)
        XCTAssertLessThanOrEqual(Double(r.falseAccepts) / Double(r.falseTotal), 0.01)
    }

    func testChordRecognitionLaptopMic() {
        let r = runChordSuite(rig: .laptopMic, types: Self.everydayTypes)
        XCTAssertGreaterThanOrEqual(report("laptop mic", r), 0.95)
        XCTAssertLessThanOrEqual(Double(r.falseAccepts) / Double(r.falseTotal), 0.01)
    }

    func testChordRecognitionUSBCableUpstrokes() {
        let r = runChordSuite(rig: .usbCable, types: Self.everydayTypes, voicingsPerChord: 2, upstroke: true)
        XCTAssertGreaterThanOrEqual(report("usb cable, upstrokes", r), 0.92)
        XCTAssertLessThanOrEqual(Double(r.falseAccepts) / Double(r.falseTotal), 0.01)
    }

    /// Naming what was played (Improvise mode): the top guess must have the same notes as
    /// the chord played (C6 and Am7/C count as the same thing).
    func testChordIdentification() {
        var right = 0, total = 0
        var misses: [String] = []
        var rng = SplitMix(seed: 5)
        for typeID in ["maj", "m", "7", "maj7", "m7", "sus2", "sus4", "dim", "m7b5", "9", "add9"] {
            for rootValue in 0..<12 {
                let chord = Chord(root: PitchClass(rootValue), type: .named(typeID))
                guard let voicing = VoicingGenerator.voicings(for: chord, tuning: .standard).first else { continue }
                var synth = GuitarSynth(sampleRate: sr)
                synth.seed = rng.next()
                let audio = Rig.direct.apply(synth.render(GuitarSynth.strum(midiNotes: voicing.midiNotes(in: .standard), at: 0.05), duration: 0.45), sampleRate: sr)
                let analyzer = AudioAnalyzer(sampleRate: sr, lowestNote: 40)
                analyzer.pitchEnabled = false
                let frame = analyzer.process(audio).compactMap { e -> PolyphonicFrame? in
                    if case let .chord(f, t) = e, t > 0.3 { return f } else { return nil }
                }.first!
                total += 1
                let guess = ChordRecognizer.identify(frame).first
                if guess?.chord.rootPosition.pitchClasses == chord.pitchClasses {
                    right += 1
                } else {
                    misses.append("\(chord.symbol) \(voicing.spacedShape) → \(guess?.chord.symbol ?? "nothing")")
                }
            }
        }
        print("identify: \(right)/\(total)")
        for m in misses.prefix(20) { print("   " + m) }
        // Naming is used by Improvise mode (phase 5), where it gets its own tuning pass.
        XCTAssertGreaterThanOrEqual(Double(right) / Double(total), 0.65)
    }

    // MARK: Plumbing and speed

    func testRingBuffer() {
        let ring = AudioRingBuffer(capacity: 1000)
        XCTAssertEqual(ring.capacity, 1024)
        var input = (0..<600).map(Float.init)
        XCTAssertTrue(input.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 600) })
        XCTAssertFalse(input.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 600) })
        var out = [Float](repeating: 0, count: 1000)
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 1000) }, 600)
        XCTAssertEqual(out[599], 599)
        input = (0..<900).map { Float($0 + 1000) }
        XCTAssertTrue(input.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 900) })
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 1000) }, 900)
        XCTAssertEqual(out[899], 1899)
    }

    /// Analysis cost per hop must leave the processor mostly idle.
    func testAnalysisSpeed() {
        let synth = GuitarSynth(sampleRate: sr)
        let audio = synth.render(GuitarSynth.strum(midiNotes: [40, 47, 52, 56, 59, 64], at: 0), duration: 2)
        let analyzer = AudioAnalyzer(sampleRate: sr)
        let start = Date()
        var pitchCount = 0, chordCount = 0
        var i = 0
        while i + 128 <= audio.count {
            for e in analyzer.process(Array(audio[i..<i + 128])) {
                if case .pitch = e { pitchCount += 1 } else { chordCount += 1 }
            }
            i += 128
        }
        let elapsed = Date().timeIntervalSince(start)
        let load = elapsed / 2.0
        print("speed: \(pitchCount) pitch readings + \(chordCount) chord frames for 2 s of audio in \(ms(elapsed)) (\(String(format: "%.1f", load * 100))% of one core)")
        #if !DEBUG
        XCTAssertLessThan(load, 0.25)
        #endif
    }

    func rms(_ x: [Float], endingAt time: Double, rate: Double) -> Float {
        let end = min(x.count, Int(time * rate)), start = max(0, end - 2048)
        guard end > start else { return 0 }
        var e: Float = 0
        for i in start..<end { e += x[i] * x[i] }
        return (e / Float(end - start)).squareRoot()
    }

    func ms(_ s: Double) -> String { String(format: "%.0f ms", s * 1000) }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
