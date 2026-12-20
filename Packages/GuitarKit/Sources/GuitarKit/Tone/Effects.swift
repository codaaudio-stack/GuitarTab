import Foundation

// Compressors, delays and reverbs for the listen-back chain.

/// The two compressor models: a slow, smooth optical leveler and a snappy pedal squash.
final class Compressor {
    private let sampleRate: Double
    private var model = 0
    private var threshold: Float = -20
    private var ratio: Float = 3
    private var attack: Float = 0
    private var releaseFast: Float = 0
    private var releaseSlow: Float = 0
    private var makeup = Smoothed(1)
    private var blend = Smoothed(1)
    private var env: Float = 0
    private var grFast: Float = 0
    private var grSlow: Float = 0
    private var values = SIMD8<Float>(repeating: -1)

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        makeup.set(time: 0.03, sampleRate: sampleRate)
        blend.set(time: 0.03, sampleRate: sampleRate)
    }

    func reset() { env = 0; grFast = 0; grSlow = 0; makeup.snap(); blend.snap() }

    private func coeff(_ seconds: Double) -> Float { Float(1 - exp(-1 / (seconds * sampleRate))) }

    func configure(model newModel: Int, values v: SIMD8<Float>) {
        guard newModel != model || v != values else { return }
        if newModel != model { reset() }
        model = newModel; values = v
        if newModel == 0 { // Optical: Peak reduction, Gain, Blend %
            threshold = -Float(v[0]) * 4
            ratio = 3
            attack = coeff(0.010)
            releaseFast = coeff(0.08)
            releaseSlow = coeff(1.5)
            let auto = -threshold * (1 - 1 / ratio) * 0.45
            makeup.target = dbToGain(auto + (v[1] - 5) * 2.4)
            blend.target = v[2] / 100
        } else { // Squash: Sustain, Attack, Level
            threshold = -Float(v[0]) * 4.5
            ratio = 8
            attack = coeff(0.001 + Double(v[1]) * 0.003)
            releaseFast = coeff(0.15)
            releaseSlow = releaseFast
            let auto = -threshold * (1 - 1 / ratio) * 0.5
            makeup.target = dbToGain(auto + (v[2] - 5) * 2.4)
            blend.target = 1
        }
    }

    @inline(__always)
    func process(_ x: Float) -> Float {
        let a = abs(x)
        env += (a > env ? attack : releaseFast) * (a - env)
        let level = gainToDB(env)
        // Soft knee, 6 dB wide.
        let over = level - threshold
        var reduction: Float = 0
        if over > 3 { reduction = over * (1 - 1 / ratio) }
        else if over > -3 { let k = over + 3; reduction = (1 - 1 / ratio) * k * k / 12 }
        grFast += (reduction > grFast ? attack : releaseFast) * (reduction - grFast)
        grSlow += (reduction > grSlow ? attack : releaseSlow) * (reduction - grSlow)
        // Optical cells let go quickly at first, then slowly: blend two release times.
        let gr = model == 0 ? max(grFast * 0.6 + grSlow * 0.4, 0) : grFast
        let wet = x * dbToGain(-gr) * makeup.next()
        let b = blend.next()
        return x * (1 - b) + wet * b
    }
}

/// Digital, tape and analog delays, synced to the preset tempo.
final class DelayProcessor {
    private let sampleRate: Double
    private let line: DelayLine
    /// The right-hand line, used for ping-pong.
    private let lineR: DelayLine
    private var model = 0
    private var time = Smoothed(0)
    private var feedback: Float = 0.25
    private var mix: Float = 0.2
    private var lp = OnePole()
    private var hp = OnePole()
    private var lpR = OnePole()
    private var hpR = OnePole()
    private var modDepth: Float = 0
    private var phaseWow: Double = 0
    private var phaseFlutter: Double = 0
    private var values = SIMD8<Float>(repeating: -1)
    private var tempo: Float = -1
    private var pingPong = false
    private var configured = false

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        line = DelayLine(capacity: Int(sampleRate * 2.6))
        lineR = DelayLine(capacity: Int(sampleRate * 2.6))
        time.set(time: 0.15, sampleRate: sampleRate)
    }

    func reset() { line.reset(); lineR.reset(); lp.z = 0; hp.z = 0; lpR.z = 0; hpR.z = 0; time.snap() }

    /// The delay in seconds for a value set: the Time knob, or the note value at the tempo when synced.
    static func seconds(_ v: SIMD8<Float>, tempo bpm: Float) -> Double {
        if v[1] >= 0.5 {
            let division = min(max(Int(v[2].rounded()), 0), ToneCatalog.delayBeats.count - 1)
            return min(60 / Double(max(bpm, 30)) * ToneCatalog.delayBeats[division], 2.5)
        }
        return min(max(Double(v[0]) / 1000, 0.02), 2.5)
    }

    /// Values: time ms, sync, division, feedback %, mix %, tone or wow, ping-pong.
    func configure(model newModel: Int, values v: SIMD8<Float>, tempo bpm: Float) {
        guard newModel != model || v != values || bpm != tempo || !configured else { return }
        let switched = newModel != model
        model = newModel; values = v; tempo = bpm
        time.target = Float(Self.seconds(v, tempo: bpm) * sampleRate)
        feedback = v[3] / 100 * 0.95
        mix = v[4] / 100
        let wasPingPong = pingPong
        pingPong = v[6] >= 0.5
        let lowpass: Double, highpass: Double
        switch newModel {
        case 0: // Digital: Tone
            lowpass = 1500 * pow(9, Double(v[5]) / 10); highpass = 60
            modDepth = 0
        case 1: // Tape: Wow
            lowpass = 3800; highpass = 140
            modDepth = Float(Double(v[5]) * 0.00022 * sampleRate)
        default: // Analog: Tone
            lowpass = 900 * pow(5, Double(v[5]) / 10); highpass = 90
            modDepth = Float(0.0002 * sampleRate)
        }
        lp.setLowpass(lowpass, sampleRate: sampleRate); lpR.setLowpass(lowpass, sampleRate: sampleRate)
        hp.setLowpass(highpass, sampleRate: sampleRate); hpR.setLowpass(highpass, sampleRate: sampleRate)
        if switched || !configured { reset(); time.snap() }
        if wasPingPong != pingPong { lineR.reset(); lpR.z = 0; hpR.z = 0 }
        configured = true
    }

    @inline(__always) private func currentDelay() -> Float {
        var d = time.next()
        if modDepth > 0 {
            phaseWow += 0.55 / sampleRate
            phaseFlutter += 5.7 / sampleRate
            if phaseWow > 1 { phaseWow -= 1 }
            if phaseFlutter > 1 { phaseFlutter -= 1 }
            let wobble = sin(2 * Double.pi * phaseWow) + (model == 1 ? 0.25 * sin(2 * Double.pi * phaseFlutter) : 0)
            d += modDepth * Float(1 + wobble)
        }
        return max(d, 4)
    }

    @inline(__always) private func shape(_ x: Float) -> Float {
        model != 0 ? tanhf(x * 1.3) / 1.3 : x   // tape and BBD saturate as they repeat
    }

    /// Mono: returns the wet signal only.
    @inline(__always)
    func process(_ x: Float) -> Float {
        var l: Float = 0, r: Float = 0
        process(x, &l, &r)
        return l
    }

    /// Adds the wet signal to left and right. With ping-pong, the first repeat is on the left,
    /// the next on the right, and so on; otherwise both sides get the same repeats.
    @inline(__always)
    func process(_ x: Float, _ left: inout Float, _ right: inout Float) {
        let d = currentDelay()
        let echo = line.read(fractional: d)
        if pingPong {
            let echoR = lineR.read(fractional: d)
            // Each bounce loses the feedback amount, so repeats fade as they do without ping-pong.
            let toRight = hpR.highpass(lpR.lowpass(echo))
            let fb = shape(hp.highpass(lp.lowpass(echoR)) * feedback)
            line.write(x + fb + antiDenormal)
            lineR.write(shape(toRight * feedback) + antiDenormal)
            let g = mix * 1.2
            left += echo * g
            right += echoR * g
        } else {
            let fb = shape(hp.highpass(lp.lowpass(echo)) * feedback)
            line.write(x + fb + antiDenormal)
            let w = echo * mix * 1.2
            left += w
            right += w
        }
    }
}

/// A spring tank: dispersive all-pass chains (the "boing"), a feedback loop per spring,
/// and the dark, splashy character of the real thing.
final class SpringTank {
    private let sampleRate: Double
    private var springs: [(chain: [Float], a: Float, line: DelayLine, delay: Int, lp: OnePole, fb: Float)] = []
    private var inHP = OnePole()
    private var inLP = OnePole()
    private var outHP = OnePole()
    var dwell: Float = 1
    var decay: Float = 0.78

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        for (i, ms) in [33.0, 41.0, 37.0].enumerated() {
            var lp = OnePole()
            lp.setLowpass(3200 - Double(i) * 400, sampleRate: sampleRate)
            let delay = Int(ms * sampleRate / 1000)
            springs.append((chain: [Float](repeating: 0, count: 36), a: 0.62 + Float(i) * 0.04,
                            line: DelayLine(capacity: delay + 8), delay: delay, lp: lp, fb: 0))
        }
        inHP.setLowpass(250, sampleRate: sampleRate)
        inLP.setLowpass(5000, sampleRate: sampleRate)
        outHP.setLowpass(180, sampleRate: sampleRate)
    }

    func reset() {
        for i in springs.indices {
            for j in springs[i].chain.indices { springs[i].chain[j] = 0 }
            springs[i].line.reset(); springs[i].lp.z = 0
        }
        inHP.z = 0; inLP.z = 0; outHP.z = 0
    }

    /// Returns the wet signal only.
    @inline(__always)
    func process(_ x: Float) -> Float {
        let drive = tanhf(inLP.lowpass(inHP.highpass(x)) * dwell)
        var out: Float = 0
        for i in springs.indices {
            // Feedback around the spring, then a chain of first-order all-passes (dispersion).
            var s = drive + springs[i].line.read(springs[i].delay) * decay
            let a = springs[i].a
            springs[i].chain.withUnsafeMutableBufferPointer { st in
                // Each stage keeps (x1, y1) packed as pairs.
                var k = 0
                while k < st.count {
                    let x1 = st[k], y1 = st[k + 1]
                    let y = -a * s + x1 + a * y1
                    st[k] = s; st[k + 1] = y
                    s = y
                    k += 2
                }
            }
            s = springs[i].lp.lowpass(s)
            springs[i].line.write(s + antiDenormal)
            out += s
        }
        return outHP.highpass(out) * 0.45
    }
}

/// Plate, room, hall, chamber and bloom: an 8-line feedback delay network with input diffusion, per-line
/// damping set from the decay time, gentle modulation and a stereo output.
final class FDNReverb {
    private let sampleRate: Double
    private var lines: [DelayLine] = []
    private var lengths: [Float] = [Float](repeating: 0, count: 8)
    private var gains: [Float] = [Float](repeating: 0, count: 8)
    private var damp: [OnePole] = [OnePole](repeating: OnePole(), count: 8)
    private var diffusers: [AllpassDiffuser] = []
    private let preDelay: DelayLine
    private var preDelaySamples = 1
    private var toneLP = OnePole()
    private var mix: Float = 0.2
    private var modDepth: Float = 0
    private var phase: Double = 0
    private var model = -1
    private var values = SIMD8<Float>(repeating: -1)
    private let o = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    private let h = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    private var toneLPR = OnePole()

    static let shapes: [[Double]] = [
        [23.7, 29.3, 33.1, 37.9, 41.3, 45.7, 49.9, 53.1],   // plate
        [11.1, 13.7, 17.3, 19.1, 23.3, 26.9, 29.3, 31.7],   // room
        [43.0, 51.1, 59.3, 67.1, 73.3, 83.9, 91.7, 101.3],  // hall
        [19.3, 23.9, 28.1, 31.7, 36.1, 40.3, 44.9, 47.3],   // chamber
        [53.3, 61.7, 71.9, 79.1, 89.3, 97.7, 107.9, 119.3], // bloom
    ]

    /// In front of the bloom tank: a cloud of taps that gets louder over up to 0.75 s, then
    /// long all-passes to smear it, so the reverb swells up behind a note instead of hitting.
    private var bloomDiffusers: [AllpassDiffuser] = []
    private let bloomLine: DelayLine
    private static let bloomTaps = 14
    private var bloomTapAt = [Int](repeating: 1, count: FDNReverb.bloomTaps)
    private var bloomTapGain = [Float](repeating: 0, count: FDNReverb.bloomTaps)
    private var bloomOn = false

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        for _ in 0..<8 { lines.append(DelayLine(capacity: Int(0.13 * sampleRate) + 64)) }
        let scale = sampleRate / 48000
        for (ms, g) in [(142, 0.72), (107, 0.72), (379, 0.65), (277, 0.65)] as [(Double, Float)] {
            diffusers.append(AllpassDiffuser(delay: Int(ms * scale), gain: g))
        }
        for ms in [61.0, 89.0, 113.0] {
            bloomDiffusers.append(AllpassDiffuser(delay: Int(ms * scale), gain: 0.65))
        }
        bloomLine = DelayLine(capacity: Int(0.8 * sampleRate) + 8)
        preDelay = DelayLine(capacity: Int(0.21 * sampleRate))
        o.initialize(repeating: 0, count: 8)
        h.initialize(repeating: 0, count: 8)
    }

    deinit { o.deallocate(); h.deallocate() }

    func reset() {
        for l in lines { l.reset() }
        for d in diffusers { d.line.reset() }
        for d in bloomDiffusers { d.line.reset() }
        bloomLine.reset()
        preDelay.reset()
        for i in 0..<8 { damp[i].z = 0; o[i] = 0 }
        toneLP.z = 0; toneLPR.z = 0
    }

    /// model 1 = plate, 2 = room, 3 = hall, 4 = chamber, 5 = bloom (the catalog order after spring).
    /// Values: decay s, pre-delay ms (bloom amount 0…10 for bloom), mix %, tone.
    func configure(model newModel: Int, values v: SIMD8<Float>) {
        guard newModel != model || v != values else { return }
        if newModel != model { reset() }
        model = newModel; values = v
        let shape = FDNReverb.shapes[min(max(newModel - 1, 0), FDNReverb.shapes.count - 1)]
        let decay = max(Double(v[0]), 0.1)
        bloomOn = newModel == 5
        if bloomOn {
            let amount = Double(v[1]) / 10
            let span = (0.1 + 0.6 * amount) * sampleRate
            var total: Float = 0
            for k in 0..<Self.bloomTaps {
                let f = Double(k + 1) / Double(Self.bloomTaps)
                // Slightly uneven spacing so the taps don't buzz at a fixed rate.
                bloomTapAt[k] = max(1, Int(span * f * (1 + 0.07 * sin(Double(k) * 2.3))))
                bloomTapGain[k] = Float(pow(f, 2))
                total += bloomTapGain[k]
            }
            for k in 0..<Self.bloomTaps { bloomTapGain[k] /= total / 2.5 }
            preDelaySamples = 1
        } else {
            preDelaySamples = max(1, Int(Double(v[1]) / 1000 * sampleRate))
        }
        mix = v[2] / 100
        let tone = Double(v[3]) / 10
        for i in 0..<8 {
            let len = shape[i] / 1000 * sampleRate
            lengths[i] = Float(len)
            gains[i] = Float(pow(10, -3 * len / (decay * sampleRate)))
            let brightness: Double = newModel == 1 ? 1.5 : newModel == 4 ? 0.8 : newModel == 5 ? 1.2 : 1
            damp[i].setLowpass(1800 * pow(6, tone) * brightness, sampleRate: sampleRate)
        }
        toneLP.setLowpass(2500 * pow(5, tone), sampleRate: sampleRate)
        toneLPR.setLowpass(2500 * pow(5, tone), sampleRate: sampleRate)
        modDepth = newModel == 2 ? 0 : Float((newModel == 5 ? 0.0014 : 0.0006) * sampleRate)
    }

    /// Adds the wet signal to left and right.
    @inline(__always)
    func process(_ x: Float, _ left: inout Float, _ right: inout Float) {
        preDelay.write(x)
        var s = preDelay.read(preDelaySamples)
        for d in diffusers { s = d.process(s) }
        if bloomOn {
            bloomLine.write(s)
            var cloud: Float = 0
            for k in 0..<Self.bloomTaps { cloud += bloomLine.read(bloomTapAt[k]) * bloomTapGain[k] }
            s = cloud
            for d in bloomDiffusers { s = d.process(s) }
        }
        phase += 0.7 / sampleRate
        if phase > 1 { phase -= 1 }
        let m = Float(sin(2 * Double.pi * phase)) * modDepth
        // Read each line (two of them slowly modulated to avoid metallic ringing).
        for i in 0..<8 {
            let len = lengths[i] + (i == 1 ? m : i == 5 ? -m : 0)
            o[i] = damp[i].lowpass(lines[i].read(fractional: len)) * gains[i]
        }
        // Hadamard mix (8×8, normalised).
        for i in 0..<8 { h[i] = o[i] }
        var size = 1
        while size < 8 {
            var i = 0
            while i < 8 {
                for j in i..<(i + size) {
                    let a = h[j], b = h[j + size]
                    h[j] = a + b; h[j + size] = a - b
                }
                i += size * 2
            }
            size *= 2
        }
        let norm: Float = 0.35355339 // 1/√8
        for i in 0..<8 { lines[i].write(h[i] * norm + s * (i % 2 == 0 ? 0.5 : -0.5) + antiDenormal) }
        let l = (o[0] - o[2] + o[4] - o[6] + o[1] * 0.5) * 0.5
        let r = (o[1] - o[3] + o[5] - o[7] - o[0] * 0.5) * 0.5
        let w = mix * 1.3
        left += toneLP.lowpass(l) * w
        right += toneLPR.lowpass(r) * w
    }
}
