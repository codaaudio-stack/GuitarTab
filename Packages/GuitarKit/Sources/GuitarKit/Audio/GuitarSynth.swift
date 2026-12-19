import Foundation

/// A plucked steel-string model built from inharmonic partials. It is used to test note
/// detection with guitar-like sound, and can be used for chord and scale playback.
///
/// Each partial follows h·f0·√(1 + B·h²) (string stiffness), is shaped by the pick position
/// and pickup position, decays faster the higher it is, and starts with a short pick-noise
/// burst and a slight sharp-then-settle pitch glide, as real strings do.
public struct GuitarSynth: Sendable {
    public struct Note: Sendable {
        public var midi: Double
        public var start: Double
        public var velocity: Double
        public init(midi: Double, start: Double, velocity: Double = 0.8) {
            self.midi = midi
            self.start = start
            self.velocity = velocity
        }
    }

    public var sampleRate: Double
    public var inharmonicity = 0.00008
    /// Pick position as a fraction of the string from the bridge.
    public var pickPosition = 0.16
    /// Electric pickup position as a fraction of the string from the bridge; nil for an
    /// acoustic body (no pickup comb filtering).
    public var pickupPosition: Double? = 0.22
    /// How long the fundamental takes to fall by 60 dB, in seconds.
    public var sustain = 3.0
    public var a4 = 440.0
    public var seed: UInt64 = 1

    public init(sampleRate: Double) { self.sampleRate = sampleRate }

    /// Renders the notes into a mono buffer of the given length.
    public func render(_ notes: [Note], duration: Double) -> [Float] {
        let count = Int(duration * sampleRate)
        var out = [Double](repeating: 0, count: count)
        var rng = SplitMix(seed: seed)
        for note in notes {
            let f0 = a4 * pow(2, (note.midi - 69) / 12)
            let startIndex = Int(note.start * sampleRate)
            guard startIndex < count else { continue }
            let nyquistLimit = min(sampleRate * 0.45, 12000)
            var h = 1
            while true {
                let hd = Double(h)
                let fh = hd * f0 * (1 + inharmonicity * hd * hd).squareRoot()
                if fh > nyquistLimit || h > 60 { break }
                var amp = abs(sin(Double.pi * hd * pickPosition)) / pow(hd, 0.85)
                if let pickup = pickupPosition { amp *= 0.25 + abs(sin(Double.pi * hd * pickup)) }
                amp *= note.velocity * (0.85 + 0.3 * rng.unit())
                let t60 = sustain * pow(110 / max(f0, 110), 0.3) / (1 + fh / 1200)
                let decayPerSample = exp(log(0.001) / (t60 * sampleRate))
                var phase = rng.unit() * 2 * Double.pi
                var envelope = amp
                for i in startIndex..<count {
                    let t = Double(i - startIndex) / sampleRate
                    // Strings start a few cents sharp and settle within ~50 ms.
                    let glide = 1 + 0.0025 * exp(-t / 0.025)
                    phase += 2 * Double.pi * fh * glide / sampleRate
                    let attack = min(1, t / 0.0015)
                    out[i] += envelope * attack * sin(phase)
                    envelope *= decayPerSample
                    if envelope < 1e-6 { break }
                }
                h += 1
            }
            // Pick noise: a short decaying burst of brightened noise.
            let burst = Int(0.012 * sampleRate)
            var last = 0.0
            for i in startIndex..<min(count, startIndex + burst) {
                let n = rng.unit() * 2 - 1
                let bright = n - 0.6 * last
                last = n
                let t = Double(i - startIndex) / Double(burst)
                out[i] += 0.06 * note.velocity * bright * (1 - t) * (1 - t)
            }
        }
        return out.map { Float($0 * 0.25) }
    }

    /// Notes for a strum of a voicing: low to high (a downstroke) or high to low.
    public static func strum(midiNotes: [Int], at start: Double, spread: Double = 0.02, downstroke: Bool = true,
                             velocity: Double = 0.8, detuneCents: [Double] = []) -> [Note] {
        let ordered = downstroke ? midiNotes : midiNotes.reversed()
        return ordered.enumerated().map { i, midi in
            let detune = i < detuneCents.count ? detuneCents[i] / 100 : 0
            return Note(midi: Double(midi) + detune, start: start + Double(i) * spread, velocity: velocity)
        }
    }
}

/// Small deterministic random generator, so renders and tests are repeatable.
public struct SplitMix: Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// Uniform in 0..<1.
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
