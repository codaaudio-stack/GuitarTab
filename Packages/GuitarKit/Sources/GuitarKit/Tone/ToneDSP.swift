import Foundation

// Small building blocks for the listen-back tone chain. Everything here is real-time safe
// once constructed: no allocation, no locks, no Objective-C.

@inline(__always) func dbToGain(_ db: Float) -> Float { powf(10, db * 0.05) }
@inline(__always) func gainToDB(_ g: Float) -> Float { 20 * log10f(max(g, 1e-9)) }

/// Adds a tiny constant in feedback paths so that decaying tails don't fall into denormals.
let antiDenormal: Float = 1e-18

/// A second-order filter in transposed direct form II, designed with the RBJ cookbook.
struct Biquad {
    enum Kind { case lowpass, highpass, bandpass, peak, lowShelf, highShelf, allpass }

    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0

    init() {}
    init(_ kind: Kind, freq: Double, q: Double = 0.7071, gainDB: Double = 0, sampleRate: Double) {
        set(kind, freq: freq, q: q, gainDB: gainDB, sampleRate: sampleRate)
    }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    mutating func reset() { z1 = 0; z2 = 0 }

    mutating func set(_ kind: Kind, freq: Double, q: Double = 0.7071, gainDB: Double = 0, sampleRate: Double) {
        let f = min(max(freq, 5), sampleRate * 0.49)
        let w = 2 * Double.pi * f / sampleRate
        let cw = cos(w), sw = sin(w)
        let alpha = sw / (2 * max(q, 0.05))
        let a = pow(10, gainDB / 40)
        var nb0 = 1.0, nb1 = 0.0, nb2 = 0.0, na0 = 1.0, na1 = 0.0, na2 = 0.0
        switch kind {
        case .lowpass:
            nb0 = (1 - cw) / 2; nb1 = 1 - cw; nb2 = (1 - cw) / 2
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .highpass:
            nb0 = (1 + cw) / 2; nb1 = -(1 + cw); nb2 = (1 + cw) / 2
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .bandpass:
            nb0 = alpha; nb1 = 0; nb2 = -alpha
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .allpass:
            nb0 = 1 - alpha; nb1 = -2 * cw; nb2 = 1 + alpha
            na0 = 1 + alpha; na1 = -2 * cw; na2 = 1 - alpha
        case .peak:
            nb0 = 1 + alpha * a; nb1 = -2 * cw; nb2 = 1 - alpha * a
            na0 = 1 + alpha / a; na1 = -2 * cw; na2 = 1 - alpha / a
        case .lowShelf:
            let s = 2 * sqrt(a) * alpha
            nb0 = a * ((a + 1) - (a - 1) * cw + s)
            nb1 = 2 * a * ((a - 1) - (a + 1) * cw)
            nb2 = a * ((a + 1) - (a - 1) * cw - s)
            na0 = (a + 1) + (a - 1) * cw + s
            na1 = -2 * ((a - 1) + (a + 1) * cw)
            na2 = (a + 1) + (a - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(a) * alpha
            nb0 = a * ((a + 1) + (a - 1) * cw + s)
            nb1 = -2 * a * ((a - 1) + (a + 1) * cw)
            nb2 = a * ((a + 1) + (a - 1) * cw - s)
            na0 = (a + 1) - (a - 1) * cw + s
            na1 = 2 * ((a - 1) - (a + 1) * cw)
            na2 = (a + 1) - (a - 1) * cw - s
        }
        b0 = Float(nb0 / na0); b1 = Float(nb1 / na0); b2 = Float(nb2 / na0)
        a1 = Float(na1 / na0); a2 = Float(na2 / na0)
    }

    /// Magnitude response at a frequency, for tests and drawing.
    func magnitude(at freq: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * freq / sampleRate
        let (c1, s1, c2, s2) = (cos(w), -sin(w), cos(2 * w), -sin(2 * w))
        let nr = Double(b0) + Double(b1) * c1 + Double(b2) * c2
        let ni = Double(b1) * s1 + Double(b2) * s2
        let dr = 1 + Double(a1) * c1 + Double(a2) * c2
        let di = Double(a1) * s1 + Double(a2) * s2
        return sqrt((nr * nr + ni * ni) / (dr * dr + di * di))
    }
}

/// A one-pole low-pass (and, by subtraction, high-pass).
struct OnePole {
    var a: Float = 0
    var z: Float = 0

    mutating func setLowpass(_ freq: Double, sampleRate: Double) {
        a = Float(exp(-2 * Double.pi * min(freq, sampleRate * 0.49) / sampleRate))
    }

    @inline(__always) mutating func lowpass(_ x: Float) -> Float {
        z = x + a * (z - x)
        return z
    }

    @inline(__always) mutating func highpass(_ x: Float) -> Float { x - lowpass(x) }
}

/// Removes DC that asymmetric clipping creates.
struct DCBlocker {
    var r: Float = 0.9995
    var x1: Float = 0, y1: Float = 0
    mutating func set(cutoff: Double = 10, sampleRate: Double) {
        r = Float(exp(-2 * Double.pi * cutoff / sampleRate))
    }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = x - x1 + r * y1
        x1 = x; y1 = y
        return y
    }
}

/// Glides a value toward a target so gain changes don't click.
struct Smoothed {
    var value: Float
    var target: Float
    var coeff: Float = 0.999

    init(_ v: Float) { value = v; target = v }

    mutating func set(time: Double, sampleRate: Double) {
        coeff = Float(exp(-1 / max(time * sampleRate, 1)))
    }

    @inline(__always) mutating func next() -> Float {
        value = target + coeff * (value - target)
        return value
    }

    mutating func snap() { value = target }
}

/// Zeroth-order modified Bessel function, for Kaiser windows.
func besselI0(_ x: Double) -> Double {
    var sum = 1.0, term = 1.0
    let q = x * x / 4
    for k in 1..<40 {
        term *= q / Double(k * k)
        sum += term
        if term < sum * 1e-12 { break }
    }
    return sum
}

/// Windowed-sinc low-pass taps (Kaiser window). `cutoff` is in cycles per sample.
func kaiserLowpass(taps: Int, cutoff: Double, beta: Double) -> [Float] {
    let m = Double(taps - 1)
    let i0b = besselI0(beta)
    var h = (0..<taps).map { n -> Double in
        let t = Double(n) - m / 2
        let sinc = t == 0 ? 2 * cutoff : sin(2 * Double.pi * cutoff * t) / (Double.pi * t)
        let r = 2 * Double(n) / m - 1
        return sinc * besselI0(beta * sqrt(max(0, 1 - r * r))) / i0b
    }
    let sum = h.reduce(0, +)
    h = h.map { $0 / sum }
    return h.map(Float.init)
}

/// Polyphase 4× up- and down-sampler, so the clipping stages don't alias.
///
/// 96-tap Kaiser filters: flat to about 15 kHz at 48 kHz, and over 80 dB down past 28 kHz.
/// Together the pair adds about 24 samples (0.5 ms at 48 kHz) of delay.
final class Oversampler {
    static let factor = 4
    let taps: Int
    private let phaseTaps: Int
    private let h: UnsafeMutablePointer<Float>
    /// Interpolation phases, reordered so each phase is contiguous: phase p, tap k.
    private let poly: UnsafeMutablePointer<Float>
    private let upHistory: UnsafeMutablePointer<Float>
    private var upPos = 0
    private let downHistory: UnsafeMutablePointer<Float>
    private var downPos = 0

    var latencyBaseSamples: Int { (taps - 1) / Oversampler.factor }

    init(taps: Int = 96) {
        self.taps = taps
        phaseTaps = taps / Oversampler.factor
        let design = kaiserLowpass(taps: taps, cutoff: 0.5 / Double(Oversampler.factor) * 0.8, beta: 8.6)
        h = .allocate(capacity: taps)
        poly = .allocate(capacity: taps)
        for i in 0..<taps { h[i] = design[i] }
        for p in 0..<Oversampler.factor {
            for k in 0..<phaseTaps { poly[p * phaseTaps + k] = design[k * Oversampler.factor + p] * Float(Oversampler.factor) }
        }
        // Doubled histories so a window is always contiguous.
        upHistory = .allocate(capacity: phaseTaps * 2)
        upHistory.initialize(repeating: 0, count: phaseTaps * 2)
        downHistory = .allocate(capacity: taps * 2)
        downHistory.initialize(repeating: 0, count: taps * 2)
    }

    deinit {
        h.deallocate(); poly.deallocate(); upHistory.deallocate(); downHistory.deallocate()
    }

    func reset() {
        upHistory.update(repeating: 0, count: phaseTaps * 2)
        downHistory.update(repeating: 0, count: taps * 2)
        upPos = 0; downPos = 0
    }

    /// Writes `count × 4` samples to `output`.
    func up(_ input: UnsafePointer<Float>, count: Int, into output: UnsafeMutablePointer<Float>) {
        let pt = phaseTaps
        for i in 0..<count {
            upPos = upPos == 0 ? pt - 1 : upPos - 1
            upHistory[upPos] = input[i]
            upHistory[upPos + pt] = input[i]
            let window = upHistory + upPos   // newest first
            for p in 0..<Oversampler.factor {
                let c = poly + p * pt
                var acc: Float = 0
                for k in 0..<pt { acc += c[k] * window[k] }
                output[i * Oversampler.factor + p] = acc
            }
        }
    }

    /// Reads `count × 4` samples from `input`, writes `count`.
    func down(_ input: UnsafePointer<Float>, count: Int, into output: UnsafeMutablePointer<Float>) {
        let n = taps
        for i in 0..<count {
            for p in 0..<Oversampler.factor {
                downPos = downPos == 0 ? n - 1 : downPos - 1
                let x = input[i * Oversampler.factor + p]
                downHistory[downPos] = x
                downHistory[downPos + n] = x
            }
            let window = downHistory + downPos
            var acc: Float = 0
            for k in 0..<n { acc += h[k] * window[k] }
            output[i] = acc
        }
    }
}

/// A delay line with fractional reads, sized once.
final class DelayLine {
    let capacity: Int
    private let buffer: UnsafeMutablePointer<Float>
    private var pos = 0

    init(capacity: Int) {
        self.capacity = max(capacity, 4)
        buffer = .allocate(capacity: self.capacity)
        buffer.initialize(repeating: 0, count: self.capacity)
    }

    deinit { buffer.deallocate() }

    func reset() { buffer.update(repeating: 0, count: capacity); pos = 0 }

    @inline(__always) func write(_ x: Float) {
        buffer[pos] = x
        pos += 1
        if pos == capacity { pos = 0 }
    }

    /// The sample written `delay` samples ago (1 = the last write).
    @inline(__always) func read(_ delay: Int) -> Float {
        var i = pos - delay
        if i < 0 { i += capacity }
        return buffer[i]
    }

    /// Cubic (Hermite) interpolated read for modulated delays.
    @inline(__always) func read(fractional delay: Float) -> Float {
        let d = min(max(delay, 2), Float(capacity - 3))
        let whole = Int(d)
        let f = d - Float(whole)
        let xm1 = read(whole - 1), x0 = read(whole), x1 = read(whole + 1), x2 = read(whole + 2)
        let c1 = 0.5 * (x1 - xm1)
        let c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2
        let c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * f + c2) * f + c1) * f + x0
    }
}

/// A Schroeder all-pass diffuser.
struct AllpassDiffuser {
    let line: DelayLine
    var delay: Int
    var gain: Float

    init(delay: Int, gain: Float) {
        line = DelayLine(capacity: delay + 4)
        self.delay = delay
        self.gain = gain
    }

    @inline(__always) func process(_ x: Float) -> Float {
        let d = line.read(delay)
        let v = x + gain * d
        line.write(v)
        return d - gain * v
    }
}
