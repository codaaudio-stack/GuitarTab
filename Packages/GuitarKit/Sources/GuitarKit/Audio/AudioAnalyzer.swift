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

    private var history: [Float]
    private var filled = 0
    private var sinceP = 0
    private var sinceC = 0
    private var totalSamples = 0

    /// - Parameter lowestNote: MIDI note of the lowest open string (40 for standard E, 35 for a
    ///   7-string B, 33 for drop A). The single-note window is sized to just over two periods
    ///   of a note two semitones below it, so standard tuning reacts faster than a 7-string.
    public init(sampleRate: Double, lowestNote: Int = 33) {
        self.sampleRate = sampleRate
        let lowest = 440 * pow(2, Double(lowestNote - 2 - 69) / 12)
        let window = Int((2.1 * sampleRate / lowest).rounded(.up))
        pitch = PitchDetector(sampleRate: sampleRate, windowSize: window + window % 2, minFrequency: lowest * 0.98)
        chords = PolyphonicDetector(sampleRate: sampleRate)
        chords.noteRange = (lowestNote - 2)...90
        pitchHop = max(64, Int(sampleRate * 256 / 48000))
        chordHop = max(256, Int(sampleRate * 1024 / 48000))
        history = [Float](repeating: 0, count: max(pitch.windowSize, chords.windowSize))
    }

    public func reset() {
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
                    events.append(.pitch(history.withUnsafeBufferPointer { pitch.detect($0) }, time: time))
                }
            }
            if sinceC >= chordHop {
                sinceC = 0
                if chordsEnabled && filled >= chords.windowSize {
                    events.append(.chord(history.withUnsafeBufferPointer { chords.analyze($0) }, time: time))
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
