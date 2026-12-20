import Foundation
import XCTest
@testable import GuitarKit

/// Replays real recordings (made with the Tuner's "Record test") through the detectors and
/// prints what was heard over time. Set GUITARTAB_RECORDINGS to a folder holding the
/// "GuitarTab diagnostic …" folders; the test is skipped otherwise, so recordings never
/// need to leave the player's machine.
final class RecordingReplayTests: XCTestCase {
    func testReplayRecordings() throws {
        guard let root = ProcessInfo.processInfo.environment["GUITARTAB_RECORDINGS"] else {
            throw XCTSkip("Set GUITARTAB_RECORDINGS to replay real recordings")
        }
        if let share = ProcessInfo.processInfo.environment["GUITARTAB_OCTAVE_SHARE"].flatMap(Float.init) {
            AudioAnalyzer.octaveShare = share
            print("octave share: \(share)")
        }
        let fm = FileManager.default
        let folders = try fm.contentsOfDirectory(atPath: root).filter { $0.hasPrefix("GuitarTab") }.sorted()
        XCTAssertFalse(folders.isEmpty, "No recordings found in \(root)")
        for folder in folders {
            let url = URL(fileURLWithPath: root).appendingPathComponent(folder).appendingPathComponent("input.wav")
            guard let (samples, rate) = try? Self.readWav(url) else { print("skip \(folder): no input.wav"); continue }
            print("\n=== \(folder): \(samples.count) samples at \(rate) Hz ===")
            Self.report(samples: samples, sampleRate: rate)
        }
    }

    /// Prints one line per steady note (start, end, note, median cents, spread) and per chord
    /// frame that changed, so a whole take reads like a log.
    static func report(samples: [Float], sampleRate: Double, lowestNote: Int = 40) {
        let analyzer = AudioAnalyzer(sampleRate: sampleRate, lowestNote: lowestNote)
        analyzer.pitch.minimumLevel = pow(10, -50.0 / 20)
        analyzer.chords.minimumLevel = pow(10, -50.0 / 20)
        var stabilizer = NoteStabilizer()
        var current: (note: Int, start: Double, cents: [Double])?
        var raw = 0, rawNil = 0
        var lastChord = ""
        let chordMode = ProcessInfo.processInfo.environment["GUITARTAB_CHORD_RUNS"] != nil
        var run: (name: String, start: Double, end: Double, count: Int, level: Float, notes: String) = ("", 0, 0, 0, 0, "")
        func flushRun() {
            guard run.count > 0 else { return }
            print(String(format: "  %6.2f–%6.2f s  %-10@ ×%3d  peak %5.1f dB  %@", run.start, run.end, run.name as NSString,
                         run.count, 20 * log10(Double(max(run.level, 1e-9))), run.notes))
            run.count = 0
        }
        func flush(_ end: Double) {
            guard let c = current else { return }
            let sorted = c.cents.sorted()
            let med = sorted[sorted.count / 2]
            let spread = (sorted.last ?? 0) - (sorted.first ?? 0)
            print(String(format: "  %6.2f–%6.2f s  %@%d  %+6.1f c  (spread %4.1f, %d readings)",
                         c.start, end, PitchClass(c.note).name(.sharps), c.note / 12 - 1, med, spread, c.cents.count))
            current = nil
        }
        var offset = 0
        while offset < samples.count {
            let n = min(512, samples.count - offset)
            let events = samples[offset..<offset + n].withUnsafeBufferPointer { analyzer.process($0) }
            offset += n
            for e in events {
                switch e {
                case let .pitch(r, t):
                    if chordMode { continue }
                    raw += 1
                    if r == nil { rawNil += 1 }
                    let note = stabilizer.update(r)
                    if note != current?.note { flush(t); if let note { current = (note, t, []) } }
                    if note != nil { current?.cents.append(stabilizer.cents) }
                case let .chord(frame, t):
                    let name: String
                    if frame.notes.count >= 2 {
                        name = ChordRecognizer.identify(frame, style: .sharps, limit: 1, lowestNote: lowestNote).first?.chord.prettySymbol ?? "?"
                    } else {
                        name = frame.notes.isEmpty ? "–" : "1 note"
                    }
                    let notes = frame.notes.map { PitchClass($0.midi).name(.sharps) + "\($0.midi / 12 - 1)" }.joined(separator: " ")
                    if chordMode {
                        // Run-length summary of every frame: name, frame count, level, notes.
                        if name == run.name { run.count += 1; run.end = t; run.level = max(run.level, frame.level) }
                        else {
                            flushRun()
                            run = (name, t, t, 1, frame.level, notes)
                        }
                    } else {
                        let line = notes + (frame.notes.count >= 2 ? "  → " + name : "")
                        if line != lastChord, frame.notes.count >= 3 {
                            print(String(format: "  %6.2f s  chord frame: ", t) + line)
                        }
                        lastChord = line
                    }
                }
            }
        }
        flushRun()
        flush(Double(samples.count) / sampleRate)
        print("  pitch readings: \(raw), without a pitch: \(rawNil)")
    }

    static func readWav(_ url: URL) throws -> ([Float], Double) {
        let d = try Data(contentsOf: url)
        func u32(_ o: Int) -> UInt32 { d.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
        func u16(_ o: Int) -> UInt16 { d.subdata(in: o..<o + 2).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) } }
        var o = 12
        var rate = 48000.0, format: UInt16 = 3, bits: UInt16 = 32
        while o + 8 <= d.count {
            let id = String(decoding: d[o..<o + 4], as: UTF8.self)
            let size = Int(u32(o + 4))
            if id == "fmt " { format = u16(o + 8); rate = Double(u32(o + 12)); bits = u16(o + 22) }
            if id == "data" {
                let body = d.subdata(in: o + 8..<min(d.count, o + 8 + size))
                if format == 3 && bits == 32 {
                    return (body.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }, rate)
                }
                if format == 1 && bits == 16 {
                    return (body.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }, rate)
                }
                throw CocoaError(.fileReadCorruptFile)
            }
            o += 8 + size + (size & 1)
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}
