import Foundation

/// A note found in a polyphonic frame.
public struct DetectedNote: Sendable, Equatable {
    public var midi: Int
    public var frequency: Double
    /// Strength relative to the strongest note in the frame (the strongest is 1).
    public var strength: Float
    /// Offset from the guitar's own tuning grid, in cents. Played notes sit near 0; a
    /// string's 7th harmonic, which can pass for a note, sits about 30 cents flat.
    public var cents: Double = 0

    public var pitchClass: PitchClass { PitchClass(midi) }
}

/// The result of analysing one frame of a strummed chord.
public struct PolyphonicFrame: Sendable, Equatable {
    public var notes: [DetectedNote]
    /// RMS level of the frame (linear).
    public var level: Float
    /// Positive spectral change since the previous frame. Spikes on a new pick or strum.
    public var onset: Float

    public static let silent = PolyphonicFrame(notes: [], level: 0, onset: 0)

    /// The lowest note with a usable strength: the chord's bass.
    public var bass: DetectedNote? { notes.filter { $0.strength >= 0.12 }.min { $0.midi < $1.midi } }

    /// Strength of each pitch class: the strongest note of that pitch class.
    public var pitchClassStrengths: [Float] {
        var w = [Float](repeating: 0, count: 12)
        for n in notes { w[n.pitchClass.value] = max(w[n.pitchClass.value], n.strength) }
        return w
    }
}

/// Finds the notes in a chord using iterative harmonic-sum estimation and cancellation
/// (after Klapuri, "Multiple fundamental frequency estimation by summing harmonic amplitudes",
/// ISMIR 2006): whiten the spectrum, find the candidate pitch whose harmonics carry the most
/// energy, remove those harmonics with spectral smoothing, and repeat until adding another
/// note no longer explains enough of the remaining energy.
public final class PolyphonicDetector {
    public let sampleRate: Double
    public let windowSize: Int
    /// Lowest and highest candidate notes (MIDI). The default reaches a 7-string drop A
    /// down to E1 and up to fret 24 on the high E string, with margin.
    public var noteRange: ClosedRange<Int> = 28...90 { didSet { buildCandidates() } }
    /// Most notes reported per frame.
    public var maxNotes = 8
    /// Frames quieter than this RMS level report no notes (about −54 dBFS).
    public var minimumLevel: Float = 0.002
    /// A note must reach this share of the first note's salience to count.
    public var minimumRelativeSalience: Float = 0.06
    /// How far (in semitones) a note may sit from the guitar's tuning grid and still count.
    public var maxDetune = 0.3
    /// Relative strength a note needs when it coincides with a lower note's harmonic.
    public var harmonicNoteStrength: Float = 0.6
    /// Inharmonicity coefficient of steel strings: partial h sits at h·f0·√(1 + B·h²).
    public var inharmonicity = 0.00008

    private let fftSize: Int
    private let fft: FFT
    private let window: [Float]
    private var re: [Float]
    private var im: [Float]
    private var magnitude: [Float]
    private var whitened: [Float]
    private var residual: [Float]
    /// Interpolated frequency of each spectral peak bin; −1 where the bin is not a peak.
    private var peakFrequency: [Double]
    private var previousLog: [Float]
    private var prefix: [Float]
    private var candidates: [Double] = []
    private var salience: [Float] = []
    private let binHz: Double
    private let maxPartialHz = 5500.0
    private let maxPartials = 14
    private let subdivisions = 10

    public init(sampleRate: Double, windowSize: Int? = nil) {
        self.sampleRate = sampleRate
        let w = windowSize ?? Int((sampleRate * 4096 / 48000).rounded())
        self.windowSize = w
        fftSize = (2 * w).nextPowerOfTwo
        fft = FFT(size: fftSize)
        binHz = sampleRate / Double(fftSize)
        // Hann window, normalised so a full-scale sine reads about 1.
        var win = (0..<w).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(w - 1))) }
        let sum = win.reduce(0, +)
        win = win.map { $0 * 2 / sum }
        window = win
        re = [Float](repeating: 0, count: fftSize)
        im = [Float](repeating: 0, count: fftSize)
        let half = fftSize / 2
        magnitude = [Float](repeating: 0, count: half)
        whitened = [Float](repeating: 0, count: half)
        residual = [Float](repeating: 0, count: half)
        peakFrequency = [Double](repeating: -1, count: half)
        previousLog = [Float](repeating: 0, count: half)
        prefix = [Float](repeating: 0, count: half + 1)
        buildCandidates()
    }

    private func buildCandidates() {
        let low = Double(noteRange.lowerBound) - 0.5
        let high = Double(noteRange.upperBound) + 0.5
        let steps = Int((high - low) * Double(subdivisions))
        candidates = (0...steps).map { i in
            let midi = low + Double(i) / Double(subdivisions)
            return 440 * pow(2, (midi - 69) / 12)
        }
        salience = [Float](repeating: 0, count: candidates.count)
    }

    public func analyze(_ samples: [Float]) -> PolyphonicFrame {
        samples.withUnsafeBufferPointer { analyze($0) }
    }

    /// Analyses the last `windowSize` samples.
    public func analyze(_ samples: UnsafeBufferPointer<Float>) -> PolyphonicFrame {
        let w = windowSize
        guard samples.count >= w, let base = samples.baseAddress else { return .silent }
        let x = base + (samples.count - w)
        let half = fftSize / 2

        var energy: Float = 0
        for i in 0..<w { energy += x[i] * x[i] }
        let level = (energy / Float(w)).squareRoot()

        // Magnitude spectrum.
        for i in 0..<w { re[i] = x[i] * window[i]; im[i] = 0 }
        for i in w..<fftSize { re[i] = 0; im[i] = 0 }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.forward(r.baseAddress!, i.baseAddress!) } }
        for k in 0..<half { magnitude[k] = (re[k] * re[k] + im[k] * im[k]).squareRoot() }

        // Onset strength: half-wave rectified log-spectral flux over 30 Hz – 5 kHz.
        let fluxLow = Int(30 / binHz), fluxHigh = min(half - 1, Int(5000 / binHz))
        var flux: Float = 0
        for k in fluxLow...fluxHigh {
            let v = log(1 + 1000 * magnitude[k])
            let d = v - previousLog[k]
            if d > 0 { flux += d }
            previousLog[k] = v
        }
        let onset = flux / Float(fluxHigh - fluxLow + 1)

        guard level >= minimumLevel else { return PolyphonicFrame(notes: [], level: level, onset: onset) }

        whiten(half: half)
        for k in 0..<half { residual[k] = whitened[k] }
        findPeaks(half: half)

        // Each pass takes the candidate whose harmonics carry the most energy, then removes
        // those harmonics. Strength is the salience per unit of harmonic weight, so a low
        // string with many weak partials is judged on the same scale as a high one.
        var found: [(midi: Int, frequency: Double, strength: Float)] = []
        var strongest: Float = 0
        var tuningOffset = 0.0, offsetWeight = 0.0
        var rejectedInARow = 0
        for _ in 0..<(maxNotes + 10) {
            guard let (index, value) = bestCandidate() else { break }
            let strength = value / weightSum(candidates[index])
            if strength < minimumRelativeSalience * strongest { break }
            let refined = refine(frequency: candidates[index])
            let pitch = 69 + 12 * log2(refined / 440)
            cancel(frequency: refined)

            // Real strings sit near the guitar's own tuning grid (which may be off A440 as a
            // whole). Leftovers of cancelled notes land between semitones, so skip those.
            let deviation = pitch - pitch.rounded()
            let reference = offsetWeight > 0 ? tuningOffset / offsetWeight : deviation
            var drift = abs(deviation - reference)
            drift = min(drift, 1 - drift)
            if drift > maxDetune {
                rejectedInARow += 1
                if rejectedInARow >= 3 { break }
                continue
            }
            rejectedInARow = 0
            let midi = Int(pitch.rounded())
            tuningOffset += deviation * Double(strength)
            offsetWeight += Double(strength)
            strongest = max(strongest, strength)
            if let i = found.firstIndex(where: { $0.midi == midi }) {
                found[i].strength = max(found[i].strength, strength)
                continue
            }
            found.append((midi, refined, strength))
            // Only notes that can be strings fill the slots: one sitting on a lower note's
            // harmonic is mostly dropped below, and taking its slot cost a quieter real string
            // (Gsus4's open D3 lost to D4, B5 and E6 at 20.3 s of a recorded take).
            if found.filter({ !onHarmonic($0, of: found) }).count >= maxNotes { break }
        }
        // A string's 3rd, 5th, 6th and 7th harmonics sound like a 12th, a 17th, a 19th and a
        // flat 21st above it. What's left of them after cancellation can pass for a quiet
        // extra note (the 7th harmonic of a C reads as a B♭), so a note sitting on a lower
        // note's harmonic must be clearly louder than a leftover to count.
        // Real wound strings are stiffer than the model, so their high partials (9th to 20th)
        // run well sharp: the 17th of a low E lands on F6. Those get the same rule, matched
        // against the whole range a real string's stiffness can put them in.
        found = found.filter { note in
            let isHarmonic = onHarmonic(note, of: found)
            return !isHarmonic || note.strength >= harmonicNoteStrength * strongest
        }
        let grid = offsetWeight > 0 ? tuningOffset / offsetWeight : 0
        var notes = found
            .filter { $0.strength >= minimumRelativeSalience * strongest }
            .map { note -> DetectedNote in
                let pitch = 69 + 12 * log2(note.frequency / 440) - grid
                return DetectedNote(midi: note.midi, frequency: note.frequency, strength: note.strength / max(strongest, 1e-9),
                                    cents: (pitch - pitch.rounded()) * 100)
            }
        notes.sort { $0.midi < $1.midi }
        return PolyphonicFrame(notes: notes, level: level, onset: onset)
    }

    /// Whether a note sits on a lower found note's harmonic (see `analyze`).
    private func onHarmonic(_ note: (midi: Int, frequency: Double, strength: Float), of found: [(midi: Int, frequency: Double, strength: Float)]) -> Bool {
        found.contains { lower in
            guard lower.frequency < note.frequency else { return false }
            if [3, 5, 6, 7].contains(where: { k in
                abs(12 * log2(note.frequency / partialFrequency(lower.frequency, k))) < 0.4
            }) { return true }
            let ratio = note.frequency / lower.frequency
            guard ratio > 8.5 && ratio < 26 else { return false }
            for k in 9...20 where k != 16 {
                let lo = Double(k), hi = Double(k) * (1 + 0.0006 * Double(k * k)).squareRoot()
                if ratio > lo * 0.977 && ratio < hi * 1.023 { return true }
            }
            return false
        }
    }

    /// Divides out the smoothed spectral envelope (one-third-octave mean) so loud low strings
    /// don't drown quieter high ones, keeping some of the original balance (ν = 0.33).
    private func whiten(half: Int) {
        prefix[0] = 0
        for k in 0..<half { prefix[k + 1] = prefix[k] + magnitude[k] }
        var peak: Float = 0
        for k in 0..<half { peak = max(peak, magnitude[k]) }
        let floor = max(peak * 1e-3, 1e-7)
        let ratio = pow(2.0, 1.0 / 6.0)
        for k in 0..<half {
            let lo = max(0, min(k - 3, Int(Double(k) / ratio)))
            let hi = min(half, max(k + 4, Int(Double(k) * ratio) + 1))
            let env = max((prefix[hi] - prefix[lo]) / Float(hi - lo), floor)
            whitened[k] = magnitude[k] / pow(env, 0.67)
        }
    }

    @inline(__always) private func partialFrequency(_ f0: Double, _ h: Int) -> Double {
        let hd = Double(h)
        return hd * f0 * (1 + inharmonicity * hd * hd).squareRoot()
    }

    /// The bin range searched for partial h of a candidate pitch.
    @inline(__always) private func partialBins(_ f0: Double, _ h: Int) -> (lo: Int, hi: Int, center: Double) {
        let f = partialFrequency(f0, h)
        // Half the candidate grid step (≈0.29 %) scaled by h, plus room for inharmonicity spread.
        let tolerance = f * (0.003 + 0.00004 * Double(h * h)) + 0.6 * binHz
        let lo = max(1, Int(((f - tolerance) / binHz).rounded(.down)))
        let hi = min(fftSize / 2 - 2, Int(((f + tolerance) / binHz).rounded(.up)))
        return (lo, hi, f / binHz)
    }

    /// Marks local maxima of the whitened spectrum and their interpolated frequencies. Only
    /// peaks count as partials: next to a loud low string, the bins of the semitone beside
    /// it are loud too (the window's main lobe), but they hold no peak of their own.
    private func findPeaks(half: Int) {
        var top: Float = 0
        for k in 0..<half { top = max(top, whitened[k]) }
        let floor = top * 0.01
        for k in 0..<half { peakFrequency[k] = -1 }
        for k in 2..<(half - 2) {
            let v = whitened[k]
            guard v > floor, v > whitened[k - 1], v >= whitened[k + 1] else { continue }
            let a = Double(log(magnitude[k - 1] + 1e-12)), b = Double(log(magnitude[k] + 1e-12)), c = Double(log(magnitude[k + 1] + 1e-12))
            let denom = a - 2 * b + c
            let delta = abs(denom) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (a - c) / denom)) : 0
            peakFrequency[k] = (Double(k) + delta) * binHz
        }
    }

    /// The strongest residual peak near partial h of f0, as (bin, amplitude).
    @inline(__always) private func partialPeak(_ f0: Double, _ h: Int, _ r: UnsafeBufferPointer<Float>,
                                               _ p: UnsafeBufferPointer<Double>) -> (Int, Float) {
        let f = partialFrequency(f0, h)
        let tolerance = f * (0.003 + 0.00004 * Double(h * h)) + 0.2 * binHz
        let lo = max(2, Int((f - tolerance) / binHz)), hi = min(p.count - 3, Int((f + tolerance) / binHz) + 1)
        var best = -1
        var m: Float = 0
        if lo <= hi {
            for k in lo...hi where p[k] >= 0 && abs(p[k] - f) <= tolerance && r[k] > m { m = r[k]; best = k }
        }
        return (best, m)
    }

    private func bestCandidate() -> (Int, Float)? {
        var bestIndex = -1
        var bestValue: Float = 0
        let alpha = 27.0, beta = 320.0
        residual.withUnsafeBufferPointer { r in
            peakFrequency.withUnsafeBufferPointer { p in
                for (c, f0) in candidates.enumerated() {
                    var s: Float = 0
                    var h = 1
                    while h <= maxPartials {
                        if partialFrequency(f0, h) > maxPartialHz { break }
                        let (_, m) = partialPeak(f0, h, r, p)
                        s += Float((f0 + alpha) / (Double(h) * f0 + beta)) * m
                        h += 1
                    }
                    salience[c] = s
                    if s > bestValue { bestValue = s; bestIndex = c }
                }
            }
        }
        return bestIndex >= 0 ? (bestIndex, bestValue) : nil
    }

    /// Refines a candidate's frequency from the positions of its first partial peaks.
    private func refine(frequency f0: Double) -> Double {
        var weighted = 0.0, total = 0.0
        residual.withUnsafeBufferPointer { r in
            peakFrequency.withUnsafeBufferPointer { p in
                for h in 1...6 {
                    let (k, m) = partialPeak(f0, h, r, p)
                    guard k >= 0 else { continue }
                    let hd = Double(h)
                    let estimate = p[k] / (hd * (1 + inharmonicity * hd * hd).squareRoot())
                    // Lower partials are less affected by stiffness and neighbours.
                    let w = Double(m) / hd
                    weighted += estimate * w
                    total += w
                }
            }
        }
        return total > 0 ? weighted / total : f0
    }

    private func weightSum(_ f0: Double) -> Float {
        var total = 0.0
        var h = 1
        while h <= maxPartials && partialFrequency(f0, h) <= maxPartialHz {
            total += (f0 + 27) / (Double(h) * f0 + 320)
            h += 1
        }
        return Float(total)
    }

    /// Removes a found note's partials from the residual, limited by spectral smoothness so
    /// partials it shares with other notes (octaves, fifths) are only partly removed.
    private func cancel(frequency f0: Double) {
        var amps: [Float] = []
        var ranges: [(Int, Int)] = []
        var h = 1
        while h <= 40 {
            if partialFrequency(f0, h) > maxPartialHz { break }
            let (lo, hi, center) = partialBins(f0, h)
            if lo > hi { break }
            let c = Int(center.rounded())
            // Cover the Hann main lobe (±2 bins at 2× zero padding means ±4 bins here).
            let a = max(1, min(lo, c - 4)), b = min(fftSize / 2 - 1, max(hi, c + 4))
            var m: Float = 0
            for k in lo...hi where residual[k] > m { m = residual[k] }
            amps.append(m)
            ranges.append((a, b))
            h += 1
        }
        guard !amps.isEmpty else { return }
        for i in amps.indices {
            // Smoothness: a partial can't be much louder than the mean of its neighbours
            // over roughly an octave of partials; the excess belongs to another note.
            let lo = max(0, i - 2), hi = min(amps.count - 1, i + 2)
            var mean: Float = 0
            for j in lo...hi { mean += amps[j] }
            mean /= Float(hi - lo + 1)
            let keep = amps[i] > 0 ? min(1, min(amps[i], mean * 1.15) / amps[i]) : 0
            let factor = 1 - 0.92 * keep
            for k in ranges[i].0...ranges[i].1 { residual[k] *= factor }
        }
    }
}
