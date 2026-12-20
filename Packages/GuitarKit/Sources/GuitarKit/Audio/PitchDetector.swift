import Foundation

/// One single-note pitch reading.
public struct PitchReading: Sendable, Equatable {
    /// Fundamental frequency in Hz.
    public var frequency: Double
    /// How periodic the signal is, 0…1. Clean guitar notes read above 0.9.
    public var clarity: Float
    /// RMS level of the analysed window (linear).
    public var level: Float

    public init(frequency: Double, clarity: Float, level: Float) {
        self.frequency = frequency
        self.clarity = clarity
        self.level = level
    }

    /// Fractional MIDI note number, relative to the given A4 reference.
    public func midi(a4: Double = 440) -> Double { 69 + 12 * log2(frequency / a4) }

    /// Nearest MIDI note and the offset from it in cents (−50…+50).
    public func nearestNote(a4: Double = 440) -> (midi: Int, cents: Double) {
        let m = midi(a4: a4)
        let rounded = m.rounded()
        return (Int(rounded), (m - rounded) * 100)
    }
}

/// Monophonic pitch detection using the McLeod Pitch Method (normalized square difference
/// function, computed through the FFT) with parabolic peak refinement.
///
/// MPM needs only about two periods of signal, which keeps latency low even on a 7-string's
/// low B or a drop-A string, and its "first peak above k × highest" rule avoids the octave
/// errors that plain autocorrelation makes on guitar tones with a strong second harmonic.
public final class PitchDetector {
    public let sampleRate: Double
    /// Number of samples analysed per reading.
    public let windowSize: Int
    public var minFrequency: Double { didSet { updateLags() } }
    public var maxFrequency: Double { didSet { updateLags() } }
    /// Peak-picking threshold `k`, relative to the highest normalized peak.
    public var peakThreshold: Float = 0.9
    /// Readings below this clarity are discarded.
    public var minimumClarity: Float = 0.8
    /// Readings quieter than this RMS level are discarded (about −49 dBFS). This is the
    /// noise gate: it keeps mains hum and room noise from reading as notes.
    public var minimumLevel: Float = 0.0035

    private let fft: FFT
    private var re: [Float]
    private var im: [Float]
    private var nsdf: [Float]
    private var minLag = 2
    private var maxLag = 2

    /// - Parameters:
    ///   - windowSize: samples per analysis. The default covers about two periods of 47 Hz at
    ///     48 kHz (about 43 ms); it is scaled with the sample rate when nil.
    public init(sampleRate: Double, windowSize: Int? = nil, minFrequency: Double = 50, maxFrequency: Double = 1600) {
        self.sampleRate = sampleRate
        let window = windowSize ?? Int((sampleRate * 2048 / 48000).rounded())
        self.windowSize = window
        self.minFrequency = minFrequency
        self.maxFrequency = maxFrequency
        let n = (2 * window).nextPowerOfTwo
        fft = FFT(size: n)
        re = [Float](repeating: 0, count: n)
        im = [Float](repeating: 0, count: n)
        nsdf = [Float](repeating: 0, count: window)
        updateLags()
    }

    private func updateLags() {
        minLag = max(2, Int(sampleRate / maxFrequency))
        maxLag = min(windowSize / 2, Int(sampleRate / minFrequency) + 1)
    }

    /// Analyses the last `windowSize` samples of `samples`. Passing more history than the
    /// window (up to ~25 ms) lets the low-frequency refinement filter settle first.
    public func detect(_ samples: [Float]) -> PitchReading? {
        samples.withUnsafeBufferPointer { detect($0) }
    }

    public func detect(_ samples: UnsafeBufferPointer<Float>) -> PitchReading? {
        let w = windowSize
        guard samples.count >= w, let base = samples.baseAddress else { return nil }
        let x = base + (samples.count - w)

        var sum: Float = 0
        for i in 0..<w { sum += x[i] }
        let mean = sum / Float(w)
        var energy: Float = 0
        for i in 0..<w { let v = x[i] - mean; energy += v * v }
        let level = (energy / Float(w)).squareRoot()
        guard level >= minimumLevel else { return nil }

        // Pass 1: the period from the full signal.
        let upper = computeNSDF(x, mean: mean)
        guard var (lag, clarity) = pickPeak(upper: upper), clarity >= minimumClarity else { return nil }
        // Strings that are still ringing (or ringing in sympathy) share periods with the new
        // note, so the combined waveform can repeat at an octave or a twelfth below it. Check
        // the spectrum and step up when the lower "fundamental" has almost no energy of its own.
        let corrected = subharmonicRatio > 0 ? correctSubharmonic(samples, frequency: sampleRate / lag) : sampleRate / lag
        if corrected > sampleRate / lag * 1.5 {
            let target = sampleRate / corrected
            if let refined = refinePeak(near: target, upper: upper) { lag = refined } else { lag = target }
            let i = min(max(Int(lag.rounded()), 1), upper)
            clarity = max(clarity * 0.9, nsdf[i])
        }
        var frequency = sampleRate / lag

        // Pass 2: steel strings are stiff, so upper partials run sharp (h·f0·√(1+B·h²)) and
        // pull the waveform's period sharp by up to ~10 cents on low strings. Low-pass the
        // signal to its first two or three partials and re-measure the period there, so the
        // reading follows the fundamental the way a strobe tuner does.
        if frequency < sampleRate / 12 {
            let preroll = min(samples.count - w, Int(sampleRate * 0.025))
            filtered.withUnsafeMutableBufferPointer { f in
                lowPass(from: x - preroll, count: w + preroll, cutoff: frequency * 2.6, into: f.baseAddress!)
            }
            let refined: Double? = filtered.withUnsafeBufferPointer { f in
                let y = f.baseAddress! + preroll
                var m: Float = 0
                for i in 0..<w { m += y[i] }
                let up = computeNSDF(y, mean: m / Float(w))
                return refinePeak(near: lag, upper: up)
            }
            if let refined { frequency = sampleRate / refined }
        }
        return PitchReading(frequency: frequency, clarity: clarity, level: level)
    }

    /// Ratio of energy outside the step-up candidate's harmonics to energy on them, below
    /// which the lower pitch is treated as a subharmonic.
    /// Off by default: the analyzer picks octaves from chord frames, which handles ringing
    /// strings far better. Kept for callers that run pitch detection alone.
    public var subharmonicRatio: Double = 0

    private lazy var specLength = min(Int(sampleRate * 0.085).nextPowerOfTwo / 2 * 2, 8192)
    private lazy var specFFT = FFT(size: specLength * 2)
    private lazy var specRe = [Float](repeating: 0, count: specLength * 2)
    private lazy var specIm = [Float](repeating: 0, count: specLength * 2)
    private lazy var specPower = [Float](repeating: 0, count: specLength)
    private lazy var hann: [Float] = (0..<specLength).map { Float(0.5 - 0.5 * cos(2 * Double.pi * (Double($0) + 0.5) / Double(specLength))) }

    /// Returns `frequency`, or a multiple of it (×2, ×3, repeatedly) when the spectrum shows
    /// the played note is really that higher pitch.
    private func correctSubharmonic(_ samples: UnsafeBufferPointer<Float>, frequency: Double) -> Double {
        let len = min(samples.count, specLength)
        guard len >= 256, let base = samples.baseAddress else { return frequency }
        let x = base + (samples.count - len)
        let n = specFFT.size
        let binHz = sampleRate / Double(n)
        specRe.withUnsafeMutableBufferPointer { reB in
            specIm.withUnsafeMutableBufferPointer { imB in
                hann.withUnsafeBufferPointer { wB in
                    let re = reB.baseAddress!, im = imB.baseAddress!, w = wB.baseAddress!
                    let step = Double(specLength) / Double(len)
                    for i in 0..<len { re[i] = x[i] * w[min(specLength - 1, Int(Double(i) * step))]; im[i] = 0 }
                    for i in len..<n { re[i] = 0; im[i] = 0 }
                    specFFT.forward(re, im)
                    specPower.withUnsafeMutableBufferPointer { p in
                        for i in 0..<n / 2 { p[i] = re[i] * re[i] + im[i] * im[i] }
                    }
                }
            }
        }
        let limit = min(5000, sampleRate * 0.45)
        return specPower.withUnsafeBufferPointer { pB -> Double in
            let p = pB.baseAddress!
            func partial(_ f: Double, spacing: Double) -> Double {
                let half = min(f * 0.025 + binHz, spacing * 0.4)
                let lo = max(1, Int((f - half) / binHz)), hi = min(n / 2 - 1, Int((f + half) / binHz) + 1)
                guard lo <= hi else { return 0 }
                var m: Float = 0
                for i in lo...hi where p[i] > m { m = p[i] }
                return Double(m)
            }
            var f = frequency
            for _ in 0..<4 {
                var stepped = false
                for m in [2, 3] {
                    let candidate = f * Double(m)
                    guard candidate <= maxFrequency else { continue }
                    var on = 0.0, off = 0.0
                    var k = 1
                    while Double(k) * f < limit && k <= 24 {
                        let e = partial(Double(k) * f, spacing: f)
                        if k % m == 0 { on += e } else { off += e }
                        k += 1
                    }
                    if on > 0 && off < subharmonicRatio * on { f = candidate; stepped = true; break }
                }
                if !stepped { break }
            }
            return f
        }
    }

    private lazy var filtered = [Float](repeating: 0, count: windowSize + Int(sampleRate * 0.025) + 1)

    /// Fills `nsdf` for lags 0…upper and returns upper.
    private func computeNSDF(_ x: UnsafePointer<Float>, mean: Float) -> Int {
        let w = windowSize
        let n = fft.size
        let upper = min(maxLag + 2, w - 1)
        re.withUnsafeMutableBufferPointer { reB in
            im.withUnsafeMutableBufferPointer { imB in
                nsdf.withUnsafeMutableBufferPointer { dB in
                    let re = reB.baseAddress!, im = imB.baseAddress!, d = dB.baseAddress!
                    var energy: Float = 0
                    for i in 0..<w { let v = x[i] - mean; re[i] = v; im[i] = 0; energy += v * v }
                    for i in w..<n { re[i] = 0; im[i] = 0 }
                    // Autocorrelation r(τ) through the FFT (zero-padded, so it is linear).
                    fft.forward(re, im)
                    for i in 0..<n { re[i] = re[i] * re[i] + im[i] * im[i]; im[i] = 0 }
                    fft.inverse(re, im)
                    let scale = 1 / Float(n)
                    // m(τ) = Σ x[j]² + x[j+τ]², updated incrementally; n(τ) = 2r(τ)/m(τ).
                    var m = 2 * energy
                    d[0] = 1
                    for tau in 1...upper {
                        let a = x[tau - 1] - mean
                        let b = x[w - tau] - mean
                        m -= a * a + b * b
                        d[tau] = m > 1e-12 ? 2 * re[tau] * scale / m : 0
                    }
                }
            }
        }
        return upper
    }

    /// MPM peak picking: the first key maximum within `peakThreshold` of the highest.
    private func pickPeak(upper: Int) -> (lag: Double, clarity: Float)? {
        nsdf.withUnsafeBufferPointer { dB in
            let d = dB.baseAddress!
            var firstAbove: (Int, Float)?
            var best: Float = 0
            // Key maxima: the highest point of each positive lobe after the first
            // negative-going zero crossing.
            var peaks: [(Int, Float)] = []
            var tau = 1
            while tau < upper && d[tau] > 0 { tau += 1 }
            while tau < upper {
                while tau < upper && d[tau] <= 0 { tau += 1 }
                var peakLag = -1
                var peakValue: Float = 0
                while tau < upper && d[tau] > 0 {
                    if d[tau] > peakValue { peakValue = d[tau]; peakLag = tau }
                    tau += 1
                }
                if peakLag >= minLag && peakLag <= maxLag {
                    peaks.append((peakLag, peakValue))
                    best = max(best, peakValue)
                }
            }
            guard best > 0 else { return nil }
            firstAbove = peaks.first { $0.1 >= peakThreshold * best }
            guard let (l, v) = firstAbove else { return nil }
            let (lag, height) = parabola(d, l, upper: upper, fallback: v)
            return (lag, min(1, height))
        }
    }

    /// The refined peak of the current NSDF within ±8 % of an earlier lag.
    private func refinePeak(near lag: Double, upper: Int) -> Double? {
        nsdf.withUnsafeBufferPointer { dB in
            let d = dB.baseAddress!
            let lo = max(2, Int(lag * 0.92)), hi = min(upper - 1, Int(lag * 1.08) + 1)
            guard lo < hi else { return nil }
            var k = lo
            for i in lo...hi where d[i] > d[k] { k = i }
            guard k > lo && k < hi, d[k] > 0.5 else { return nil }
            return parabola(d, k, upper: upper, fallback: d[k]).lag
        }
    }

    private func parabola(_ d: UnsafePointer<Float>, _ l: Int, upper: Int, fallback: Float) -> (lag: Double, height: Float) {
        guard l > 1 && l + 1 <= upper else { return (Double(l), fallback) }
        let y0 = Double(d[l - 1]), y1 = Double(d[l]), y2 = Double(d[l + 1])
        let denom = y0 - 2 * y1 + y2
        guard abs(denom) > 1e-12 else { return (Double(l), fallback) }
        let delta = 0.5 * (y0 - y2) / denom
        guard abs(delta) < 1 else { return (Double(l), fallback) }
        return (Double(l) + delta, Float(y1 - 0.25 * (y0 - y2) * delta))
    }

    /// Two cascaded Butterworth biquads (24 dB/octave).
    private func lowPass(from x: UnsafePointer<Float>, count: Int, cutoff: Double, into y: UnsafeMutablePointer<Float>) {
        let w0 = 2 * Double.pi * min(cutoff, sampleRate * 0.45) / sampleRate
        let alpha = sin(w0) / (2 * 0.7071)
        let cw = cos(w0)
        let a0 = 1 + alpha
        let b0 = Float((1 - cw) / 2 / a0), b1 = Float((1 - cw) / a0), b2 = b0
        let a1 = Float(-2 * cw / a0), a2 = Float((1 - alpha) / a0)
        for i in 0..<count { y[i] = x[i] }
        for _ in 0..<2 {
            var x1: Float = y[0], x2: Float = y[0], y1: Float = y[0], y2: Float = y[0]
            for i in 0..<count {
                let x0 = y[i]
                let out = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = x0; y2 = y1; y1 = out
                y[i] = out
            }
        }
    }
}
