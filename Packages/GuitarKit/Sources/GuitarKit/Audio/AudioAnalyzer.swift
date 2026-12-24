import Foundation

/// What the analyzer reports as audio streams in.
public enum AnalysisEvent: Sendable, Equatable {
    /// A single-note reading (nil when no clear pitch), every `pitchHop` samples.
    case pitch(PitchReading?, time: Double)
    /// A chord frame, every `chordHop` samples.
    case chord(PolyphonicFrame, time: Double)
}

/// Runs pitch and chord detection over a live stream. Feed it samples in any block size;
/// it analyses on fixed hops and reports events with stream times (seconds since start,
/// measured at the newest sample analysed). The same code runs in the app and in tests,
/// so the measured latency is the real one.
public final class AudioAnalyzer {
    public let sampleRate: Double
    public let pitch: PitchDetector
    public let chords: PolyphonicDetector
    /// Samples between single-note readings (≈5.3 ms at 48 kHz).
    public let pitchHop: Int
    /// Samples between chord frames (≈21 ms at 48 kHz).
    public let chordHop: Int
    public var pitchEnabled = true
    public var chordsEnabled = true
    /// Uses the latest chord frame to pick the octave of single-note readings (see
    /// `chooseOctave`). Needs `chordsEnabled`.
    public var octaveFromChords = true

    private var lastFrame: PolyphonicFrame?

    private var history: [Float]
    private var filled = 0
    private var sinceP = 0
    private var sinceC = 0
    private var totalSamples = 0

    /// - Parameter lowestNote: MIDI note of the lowest open string (40 for standard E, 35 for a
    ///   7-string B, 33 for drop A). The single-note window is sized to just over two periods
    ///   of a note two semitones below it, so standard tuning reacts faster than a 7-string.
    /// - Parameter chordHop: samples between chord readings; by default about 21 ms.
    public init(sampleRate: Double, lowestNote: Int = 33, chordHop: Int? = nil) {
        self.sampleRate = sampleRate
        let lowest = 440 * pow(2, Double(lowestNote - 2 - 69) / 12)
        let window = Int((2.1 * sampleRate / lowest).rounded(.up))
        pitch = PitchDetector(sampleRate: sampleRate, windowSize: window + window % 2, minFrequency: lowest * 0.98)
        chords = PolyphonicDetector(sampleRate: sampleRate)
        chords.noteRange = (lowestNote - 2)...90
        pitchHop = max(64, Int(sampleRate * 256 / 48000))
        self.chordHop = chordHop ?? max(256, Int(sampleRate * 1024 / 48000))
        history = [Float](repeating: 0, count: max(pitch.windowSize, chords.windowSize))
    }

    /// Strings still ringing from before (or in sympathy) make the combined waveform repeat
    /// at an octave or more below the note being played, and a string's strong 2nd harmonic
    /// can look like its own octave. The chord frame has already separated the ringing notes
    /// by their harmonics, so among the reading and its multiples (×2, ×3, ×4) take the
    /// lowest one the frame hears with real strength. If it hears none, keep the reading.
    /// How strong (relative to the strongest candidate) a lower octave must be to be chosen.
    nonisolated(unsafe) public static var octaveShare: Float = 0.3

    static func chooseOctave(_ reading: PitchReading, frame: PolyphonicFrame, maxFrequency: Double) -> PitchReading? {
        guard !frame.notes.isEmpty else { return reading }
        func note(_ f: Double, within cents: Double) -> DetectedNote? {
            frame.notes.filter { abs(1200 * log2($0.frequency / f)) < cents }.max { $0.strength < $1.strength }
        }
        var candidates: [(m: Int, note: DetectedNote)] = []
        for m in 1...4 {
            let f = reading.frequency * Double(m)
            guard f <= maxFrequency * 1.05, let n = note(f, within: m == 1 ? 100 : 80) else { continue }
            candidates.append((m, n))
        }
        guard let strongest = candidates.map(\.note.strength).max() else { return reading }
        guard let pick = candidates.first(where: { $0.note.strength >= octaveShare * strongest }) else { return reading }
        if pick.m == 1 {
            // Between two notes the period of the mix can land well off any string; the frame
            // knows where the string really is, so drop such a reading rather than show it.
            if abs(1200 * log2(pick.note.frequency / reading.frequency)) > 30 { return nil }
            return reading
        }
        var r = reading
        r.frequency = pick.note.frequency
        return r
    }

    public func reset() {
        lastFrame = nil
        for i in history.indices { history[i] = 0 }
        filled = 0; sinceP = 0; sinceC = 0; totalSamples = 0
    }

    public func process(_ samples: [Float]) -> [AnalysisEvent] {
        samples.withUnsafeBufferPointer { process($0) }
    }

    public func process(_ samples: UnsafeBufferPointer<Float>) -> [AnalysisEvent] {
        var events: [AnalysisEvent] = []
        var offset = 0
        let n = samples.count
        while offset < n {
            // Advance to the next hop boundary at most.
            let toP = pitchHop - sinceP, toC = chordHop - sinceC
            let step = min(n - offset, min(toP, toC))
            append(samples.baseAddress! + offset, step)
            offset += step
            sinceP += step; sinceC += step; totalSamples += step
            let time = Double(totalSamples) / sampleRate
            if sinceP >= pitchHop {
                sinceP = 0
                if pitchEnabled && filled >= pitch.windowSize {
                    var reading = history.withUnsafeBufferPointer { pitch.detect($0) }
                    if octaveFromChords, chordsEnabled, let r = reading, let frame = lastFrame {
                        reading = Self.chooseOctave(r, frame: frame, maxFrequency: pitch.maxFrequency)
                    }
                    events.append(.pitch(reading, time: time))
                }
            }
            if sinceC >= chordHop {
                sinceC = 0
                if chordsEnabled && filled >= chords.windowSize {
                    let frame = history.withUnsafeBufferPointer { chords.analyze($0) }
                    lastFrame = frame
                    events.append(.chord(frame, time: time))
                }
            }
        }
        return events
    }

    private func append(_ p: UnsafePointer<Float>, _ count: Int) {
        let size = history.count
        history.withUnsafeMutableBufferPointer { h in
            let base = h.baseAddress!
            if count >= size {
                base.update(from: p + (count - size), count: size)
            } else {
                base.update(from: base + count, count: size - count)
                (base + size - count).update(from: p, count: count)
            }
        }
        filled = min(size, filled + count)
    }
}

/// Steadies single-note readings for a tuner or scale practice: a note is reported once the
/// same semitone is read on consecutive hops, and the cents are smoothed.
public struct NoteStabilizer: Sendable {
    public var requiredReadings = 2
    public var a4 = 440.0
    private var candidate: Int?
    private var count = 0
    private var smoothedCents: Double = 0
    public private(set) var note: Int?
    public private(set) var cents: Double = 0
    public private(set) var frequency: Double = 0
    private var misses = 0

    public init(requiredReadings: Int = 2, a4: Double = 440) {
        self.requiredReadings = requiredReadings
        self.a4 = a4
    }

    /// Feeds one reading; returns the steady note, if any.
    @discardableResult
    public mutating func update(_ reading: PitchReading?) -> Int? {
        guard let reading else {
            misses += 1
            // Hold through brief dropouts (≈30 ms) so the display doesn't flicker.
            if misses > 6 { note = nil; candidate = nil; count = 0 }
            return note
        }
        misses = 0
        let (midi, c) = reading.nearestNote(a4: a4)
        if midi == candidate { count += 1 } else { candidate = midi; count = 1 }
        if count >= requiredReadings {
            if note != midi { smoothedCents = c } else { smoothedCents += 0.35 * (c - smoothedCents) }
            note = midi
            cents = smoothedCents
            frequency = reading.frequency
        }
        return note
    }
}
