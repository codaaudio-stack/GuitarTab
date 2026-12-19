import XCTest
@testable import GuitarKit

/// Tuning string by string while earlier strings keep ringing: the combined waveform can
/// repeat at an octave or more below the string just plucked. The tuner must still name the
/// new string, in the right octave.
final class OctaveTests: XCTestCase {
    var ratio = 0.4

    func run(rate: Double, inharmonicity: Double, rig: Rig, open: [Int], earlierLevel: Double) -> (correct: Int, total: Int, misses: [String]) {
        var notes: [GuitarSynth.Note] = []
        for (i, m) in open.enumerated() {
            notes.append(.init(midi: Double(m), start: 0.1 + 2.0 * Double(i), velocity: 0.8))
        }
        var synth = GuitarSynth(sampleRate: rate)
        synth.inharmonicity = inharmonicity
        synth.sustain = 6
        // Earlier strings keep ringing; render each string separately so levels can be set.
        var mix = [Float](repeating: 0, count: Int(rate * (2.0 * Double(open.count) + 0.5)))
        for (i, n) in notes.enumerated() {
            synth.seed = UInt64(i + 3)
            let one = synth.render([n], duration: Double(mix.count) / rate)
            // After the next string is plucked, this one is quieter (decayed or touched).
            let next = i + 1 < notes.count ? notes[i + 1].start : 1e9
            for j in mix.indices {
                let t = Double(j) / rate
                mix[j] += one[j] * Float(t < next ? 1 : earlierLevel)
            }
        }
        let audio = rig.apply(mix, sampleRate: rate)
        let analyzer = AudioAnalyzer(sampleRate: rate, lowestNote: 40)
        analyzer.chordsEnabled = false
        analyzer.pitch.subharmonicRatio = ratio
        var stab = NoteStabilizer()
        var correct = 0, total = 0
        var misses: [String: Int] = [:]
        for case let .pitch(r, t) in analyzer.process(audio) {
            let note = stab.update(r)
            let idx = Int((t - 0.1) / 2.0)
            let local = t - 0.1 - Double(idx) * 2.0
            guard idx >= 0, idx < open.count, local > 0.12, local < 1.9 else { continue }
            guard let note else { continue }   // a decayed string may fall under the gate
            total += 1
            if note == open[idx] { correct += 1 } else { misses["\(open[idx])→\(note)", default: 0] += 1 }
        }
        return (correct, total, misses.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) ×\($0.value)" })
    }

    func testWithoutCorrection() {
        ratio = 0
        let r = run(rate: 44100, inharmonicity: 0.0003, rig: .direct, open: [40, 45, 50, 55, 59, 64], earlierLevel: 1)
        print("WITHOUT correction:", r.correct, r.total, r.misses)
    }

    func testOpenStringsWhileOthersRing() {
        let standard = [40, 45, 50, 55, 59, 64]
        for rate in [44100.0, 48000.0] {
            for b in [0.00008, 0.0003] {
                for level in [1.0, 0.35] {
                    let r = run(rate: rate, inharmonicity: b, rig: .direct, open: standard, earlierLevel: level)
                    let share = Double(r.correct) / Double(max(r.total, 1))
                    print(String(format: "open strings %.0f Hz B=%.5f earlier×%.2f: %.1f%% correct", rate, b, level, share * 100), r.misses)
                    XCTAssertGreaterThan(share, 0.95)
                }
            }
        }
    }

    /// The high E string, with the low E ringing in sympathy two octaves below.
    func testHighStringWithSympatheticLowString() {
        let rate = 44100.0
        var synth = GuitarSynth(sampleRate: rate)
        synth.sustain = 6
        let low = synth.render([.init(midi: 40, start: 0, velocity: 0.8)], duration: 3)
        synth.seed = 9
        let high = synth.render([.init(midi: 64, start: 1, velocity: 0.8)], duration: 3)
        let mix = zip(low, high).map { $0 * 0.5 + $1 }
        let analyzer = AudioAnalyzer(sampleRate: rate, lowestNote: 40)
        analyzer.chordsEnabled = false
        analyzer.pitch.subharmonicRatio = ratio
        var stab = NoteStabilizer()
        var ok = 0, total = 0
        var seen: [String: Int] = [:]
        for case let .pitch(r, t) in analyzer.process(Rig.direct.apply(mix, sampleRate: rate)) {
            let n = stab.update(r)
            guard t > 1.12 && t < 2.8 else { continue }
            guard n != nil else { continue }
            total += 1
            if n == 64 { ok += 1 }
            seen[n.map(String.init) ?? "–", default: 0] += 1
        }
        print("high E over ringing low E: \(ok)/\(total)", seen)
        XCTAssertGreaterThan(Double(ok) / Double(total), 0.97)
    }
}
