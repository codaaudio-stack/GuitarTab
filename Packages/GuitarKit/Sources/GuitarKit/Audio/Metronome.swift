import Foundation

/// A metronome's sound, rendered sample by sample on the audio thread, so its beat never
/// drifts with the screen. Every setting can change while it plays.
///
/// The clicks are a few milliseconds of high, unpitched knock. A microphone in the room will
/// hear them, but there's nothing in them the note detector can take for a guitar note.
public final class MetronomeVoice: @unchecked Sendable {
    public static let tempoRange = 30...250
    public static let beatRange = 1...12
    public static let subdivisionRange = 1...4

    public let sampleRate: Double
    private let milliBPM = SharedInt(90_000)
    private let beatsPerBar = SharedInt(4)
    private let clicksPerBeat = SharedInt(1)
    private let gain = SharedInt(600)
    private let shownBeat = SharedInt(-1)

    /// Accent, beat and in-between clicks, one after the other.
    private let clicks: UnsafeMutablePointer<Float>
    private let clickLength: Int
    // Only the audio thread uses these while playing.
    private var phase = 1.0
    private var beat = -1
    private var sub = 0
    private var sounding = 0
    private var position: Int

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        clickLength = Int(sampleRate * 0.03)
        position = clickLength
        clicks = .allocate(capacity: clickLength * 3)
        for (i, (pitch, level)) in [(3900.0, 1.0), (3100, 0.7), (3100, 0.32)].enumerated() {
            for (j, s) in Self.click(pitch: pitch, sampleRate: sampleRate, count: clickLength).enumerated() {
                clicks[i * clickLength + j] = s * Float(level)
            }
        }
    }

    /// A fresh one, at the top of the bar, set like another.
    public convenience init(sampleRate: Double, settingsOf other: MetronomeVoice) {
        self.init(sampleRate: sampleRate)
        milliBPM.store(other.milliBPM.load())
        beatsPerBar.store(other.beatsPerBar.load())
        clicksPerBeat.store(other.clicksPerBeat.load())
        gain.store(other.gain.load())
    }

    deinit { clicks.deallocate() }

    public var tempo: Double {
        get { Double(milliBPM.load()) / 1000 }
        set { milliBPM.store(Int(min(max(newValue, Double(Self.tempoRange.lowerBound)), Double(Self.tempoRange.upperBound)) * 1000)) }
    }
    /// Beats in a bar; the first is accented (with one, none is).
    public var beats: Int {
        get { beatsPerBar.load() }
        set { beatsPerBar.store(min(max(newValue, Self.beatRange.lowerBound), Self.beatRange.upperBound)) }
    }
    /// Clicks in each beat: 1, or 2 for eighths, 3 for triplets, 4 for sixteenths.
    public var subdivision: Int {
        get { clicksPerBeat.load() }
        set { clicksPerBeat.store(min(max(newValue, Self.subdivisionRange.lowerBound), Self.subdivisionRange.upperBound)) }
    }
    /// 0…1
    public var volume: Double {
        get { Double(gain.load()) / 1000 }
        set { gain.store(Int(min(max(newValue, 0), 1) * 1000)) }
    }
    /// The beat sounding now, from 0; -1 before the first.
    public var currentBeat: Int { shownBeat.load() }

    /// Fills the buffer with the next stretch of clicks. Real-time safe.
    public func render(into out: UnsafeMutablePointer<Float>, count: Int) {
        let parts = clicksPerBeat.load(), bar = beatsPerBar.load()
        let step = Double(milliBPM.load()) / 60_000 * Double(parts) / sampleRate
        // Loudness to the ear follows the square better than the slider's own value.
        let v = Float(gain.load()) / 1000, level = v * v
        for i in 0..<count {
            if phase >= 1 {
                phase -= 1
                sub += 1
                if beat < 0 || sub >= parts {
                    sub = 0
                    beat = (beat + 1) % bar
                    shownBeat.store(beat)
                }
                sounding = sub > 0 ? 2 : (beat == 0 && bar > 1 ? 0 : 1)
                position = 0
            }
            phase += step
            if position < clickLength {
                out[i] = clicks[sounding * clickLength + position] * level
                position += 1
            } else {
                out[i] = 0
            }
        }
    }

    /// A knock like two sticks: a fast fall in pitch under a burst of bright noise. Steady
    /// partials would ring long enough to be read as a high note.
    private static func click(pitch: Double, sampleRate: Double, count: Int) -> [Float] {
        var rng = SplitMix(seed: 7)
        var last = 0.0, phase = 0.0
        let raw = (0..<count).map { i -> Double in
            let t = Double(i) / sampleRate
            phase += 2 * Double.pi * pitch * (0.45 + exp(-t / 0.002)) / sampleRate
            // The difference of neighbours takes the rumble out of the noise.
            let white = rng.unit() * 2 - 1, bright = white - last
            last = white
            let attack = min(1, t / 0.0003)
            let tail = min(1, Double(count - i) / (0.005 * sampleRate))
            return (0.5 * sin(phase) * exp(-t / 0.002) + 0.35 * bright * exp(-t / 0.004)) * attack * tail
        }
        let peak = raw.reduce(0.001) { max($0, abs($1)) }
        return raw.map { Float($0 / peak) }
    }
}

/// Finds a tempo from taps in time.
public struct TapTempo: Sendable {
    /// A pause this long starts over.
    public static let pause = 2.2
    private var taps: [Double] = []

    public init() {}

    /// Adds a tap; from the second on, returns the tempo of the last few.
    public mutating func tap(at time: Double) -> Int? {
        if let last = taps.last, time - last > Self.pause || time <= last { taps = [] }
        taps.append(time)
        if taps.count > 6 { taps.removeFirst() }
        guard taps.count >= 2, let first = taps.first else { return nil }
        let bpm = Int((60 * Double(taps.count - 1) / (time - first)).rounded())
        return min(max(bpm, MetronomeVoice.tempoRange.lowerBound), MetronomeVoice.tempoRange.upperBound)
    }
}
