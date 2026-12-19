import Foundation

// Amps and drive pedals. Both run at 4× the sample rate inside `ToneChain` so their
// clipping doesn't alias back into the audible band.

/// A triode's transfer curve: the positive swing (grid conduction) flattens sooner and
/// harder than the negative swing (cutoff), which gives tubes their even harmonics.
@inline(__always) func triode(_ x: Float) -> Float {
    x > 0 ? x / sqrtf(1 + x * x) : 1.5 * tanhf(x / 1.5)
}

/// Silicon diode pair: soft but firm.
@inline(__always) func diodeClip(_ x: Float, _ knee: Float) -> Float { knee * tanhf(x / knee) }

/// One 12AX7 gain stage: coupling cap, gain, Miller-capacitance roll-off, the tube curve,
/// and a cathode-bias shift that makes hard hits "bloom" and compress like a real stage.
struct TubeStage {
    var coupling = OnePole()
    var miller = OnePole()
    var gain: Float = 1
    var bias: Float = 0.2
    var envelope: Float = 0
    var envAttack: Float = 0.001
    var envRelease: Float = 0.0001
    var blocking: Float = 0.25
    var dc = DCBlocker()

    mutating func configure(gain: Float, bias: Float, couplingHz: Double, millerHz: Double, blocking: Float = 0.25, sampleRate: Double) {
        self.gain = gain
        self.bias = bias
        self.blocking = blocking
        coupling.setLowpass(couplingHz, sampleRate: sampleRate)
        miller.setLowpass(millerHz, sampleRate: sampleRate)
        envAttack = Float(1 - exp(-1 / (0.004 * sampleRate)))
        envRelease = Float(1 - exp(-1 / (0.12 * sampleRate)))
        dc.set(cutoff: 8, sampleRate: sampleRate)
    }

    mutating func reset() { coupling.z = 0; miller.z = 0; envelope = 0; dc.x1 = 0; dc.y1 = 0 }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let v = miller.lowpass(coupling.highpass(x) * gain)
        // Grid current charges the coupling cap and pushes the bias colder on loud hits.
        let drive = max(v, 0)
        envelope += (drive > envelope ? envAttack : envRelease) * (drive - envelope)
        let b = bias - blocking * envelope
        return dc.process(triode(v + b) - triode(b))
    }
}

/// A push-pull power section: symmetric saturation, supply sag, and the negative-feedback
/// presence and resonance controls.
struct PowerAmp {
    var drive: Float = 1
    var sag: Float = 0.3
    var sagEnv: Float = 0
    var sagAttack: Float = 0
    var sagRelease: Float = 0
    var presence = Biquad()
    var resonance = Biquad()
    var hiCut = Biquad()

    mutating func configure(drive: Float, sag: Float, presenceDB: Double, resonanceDB: Double, hiCutHz: Double, sampleRate: Double) {
        self.drive = drive
        self.sag = sag
        sagAttack = Float(1 - exp(-1 / (0.008 * sampleRate)))
        sagRelease = Float(1 - exp(-1 / (0.15 * sampleRate)))
        presence.set(.highShelf, freq: 3200, q: 0.6, gainDB: presenceDB, sampleRate: sampleRate)
        resonance.set(.peak, freq: 95, q: 0.9, gainDB: resonanceDB, sampleRate: sampleRate)
        hiCut.set(.lowpass, freq: hiCutHz, q: 0.6, sampleRate: sampleRate)
    }

    mutating func reset() { sagEnv = 0; presence.reset(); resonance.reset(); hiCut.reset() }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let g = drive / (1 + sag * sagEnv)
        let y = tanhf(x * g)
        let a = abs(y)
        sagEnv += (a > sagEnv ? sagAttack : sagRelease) * (a - sagEnv)
        return hiCut.process(resonance.process(presence.process(y)))
    }
}

/// The five amp models. Each is a voicing of the same parts: gain stages, the passive tone
/// stack, filters between stages, and a power section.
final class AmpProcessor {
    private let sampleRate: Double          // the oversampled rate
    private var model = -1
    private var values = SIMD8<Float>(repeating: -1)

    private var inputHP = Biquad()
    private var bright = Biquad()
    private var tight = Biquad()
    private var stages = [TubeStage](repeating: TubeStage(), count: 4)
    private var stageCount = 2
    private var interstage = Biquad()
    private var stack = ToneStack()
    private var post = Biquad()
    private var power = PowerAmp()
    private var preGain = Smoothed(1)
    private var stackMakeup: Float = 1
    private var outGain = Smoothed(1)
    private var cathodeFollower = false
    private let spring: SpringTank
    private var springMix: Float = 0

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        spring = SpringTank(sampleRate: sampleRate, decimation: 4)
        preGain.set(time: 0.02, sampleRate: sampleRate)
        outGain.set(time: 0.02, sampleRate: sampleRate)
    }

    func reset() {
        inputHP.reset(); bright.reset(); tight.reset(); interstage.reset(); post.reset()
        for i in stages.indices { stages[i].reset() }
        stack.reset(); power.reset(); spring.reset()
        preGain.snap(); outGain.snap()
    }

    /// `v` holds the model's knob values in catalog order.
    func configure(model newModel: Int, values v: SIMD8<Float>) {
        guard newModel != model || v != values else { return }
        let switched = newModel != model
        model = newModel
        values = v
        let fs = sampleRate
        func knob(_ i: Int) -> Double { Double(v[i]) / 10 }
        switch newModel {
        case 0: // '65 black-panel: Volume, Treble, Middle, Bass, Reverb, Bright
            let vol = knob(0)
            inputHP.set(.highpass, freq: 30, q: 0.6, sampleRate: fs)
            // The bright cap passes treble around the volume pot, so it fades as volume rises.
            let brightDB = v[5] >= 0.5 ? 9 * (1 - vol) + 1 : 0
            bright.set(.highShelf, freq: 1800, q: 0.6, gainDB: brightDB, sampleRate: fs)
            tight.set(.highpass, freq: 20, q: 0.6, sampleRate: fs)
            stageCount = 2
            stages[0].configure(gain: 1, bias: 0.35, couplingHz: 20, millerHz: 18000, blocking: 0.1, sampleRate: fs)
            stages[1].configure(gain: 2.2, bias: 0.3, couplingHz: 25, millerHz: 16000, blocking: 0.2, sampleRate: fs)
            interstage.set(.peak, freq: 1000, q: 0.7, gainDB: 0, sampleRate: fs)
            stack.set(.blackface, treble: knob(1), middle: knob(2), bass: knob(3), sampleRate: fs)
            stackMakeup = 3.2
            post.set(.peak, freq: 2500, q: 0.8, gainDB: 1, sampleRate: fs)
            power.configure(drive: 0.55, sag: 0.25, presenceDB: 0, resonanceDB: 0, hiCutHz: 12000, sampleRate: fs)
            preGain.target = dbToGain(Float(-14 + vol * 30))
            outGain.target = dbToGain(Float(4 - vol * 9))
            cathodeFollower = false
            springMix = Float(knob(4)) * 0.6
        case 1: // Plexi: Volume, Presence, Bass, Middle, Treble
            let vol = knob(0)
            inputHP.set(.highpass, freq: 40, q: 0.6, sampleRate: fs)
            bright.set(.highShelf, freq: 2500, q: 0.6, gainDB: 4 * (1 - vol), sampleRate: fs)
            tight.set(.highpass, freq: 30, q: 0.6, sampleRate: fs)
            stageCount = 2
            stages[0].configure(gain: 1, bias: 0.25, couplingHz: 30, millerHz: 14000, blocking: 0.2, sampleRate: fs)
            stages[1].configure(gain: 4.5, bias: 0.2, couplingHz: 60, millerHz: 9000, blocking: 0.3, sampleRate: fs)
            interstage.set(.peak, freq: 900, q: 0.7, gainDB: 2, sampleRate: fs)
            stack.set(.british, treble: knob(4), middle: knob(3), bass: knob(2), sampleRate: fs)
            stackMakeup = 2.2
            post.set(.peak, freq: 1600, q: 0.9, gainDB: 1.5, sampleRate: fs)
            power.configure(drive: 1.6, sag: 0.6, presenceDB: (knob(1) - 0.5) * 12, resonanceDB: 1, hiCutHz: 9000, sampleRate: fs)
            preGain.target = dbToGain(Float(-10 + vol * 30))
            outGain.target = dbToGain(Float(-1 - vol * 5))
            cathodeFollower = true
            springMix = 0
        case 2: // German Über Lead: Gain, Bass, Middle, Treble, Presence, Master
            let gain = knob(0)
            inputHP.set(.highpass, freq: 60, q: 0.7, sampleRate: fs)
            bright.set(.highShelf, freq: 1500, q: 0.6, gainDB: 2, sampleRate: fs)
            tight.set(.highpass, freq: 150, q: 0.7, sampleRate: fs)
            stageCount = 4
            stages[0].configure(gain: 1, bias: 0.25, couplingHz: 40, millerHz: 12000, blocking: 0.2, sampleRate: fs)
            stages[1].configure(gain: 9, bias: 0.2, couplingHz: 120, millerHz: 7500, blocking: 0.3, sampleRate: fs)
            stages[2].configure(gain: 6, bias: 0.25, couplingHz: 60, millerHz: 6000, blocking: 0.3, sampleRate: fs)
            stages[3].configure(gain: 2.5, bias: 0.3, couplingHz: 30, millerHz: 7000, blocking: 0.2, sampleRate: fs)
            interstage.set(.peak, freq: 700, q: 0.8, gainDB: 3, sampleRate: fs)
            stack.set(.german, treble: knob(3), middle: knob(2), bass: knob(1), sampleRate: fs)
            stackMakeup = 3
            post.set(.peak, freq: 2200, q: 1.2, gainDB: -2, sampleRate: fs)
            power.configure(drive: Float(0.8 + knob(5) * 1.6), sag: 0.45, presenceDB: (knob(4) - 0.5) * 10, resonanceDB: 2,
                            hiCutHz: 7500, sampleRate: fs)
            preGain.target = dbToGain(Float(-2 + gain * 26))
            outGain.target = dbToGain(Float(-8 - knob(5) * 3))
            cathodeFollower = true
            springMix = 0
        case 3: // Red-channel 51: Pre-gain, Low, Mid, High, Presence, Resonance
            let gain = knob(0)
            inputHP.set(.highpass, freq: 70, q: 0.7, sampleRate: fs)
            bright.set(.highShelf, freq: 2000, q: 0.6, gainDB: 4, sampleRate: fs)
            tight.set(.highpass, freq: 190, q: 0.75, sampleRate: fs)
            stageCount = 4
            stages[0].configure(gain: 1, bias: 0.2, couplingHz: 60, millerHz: 14000, blocking: 0.2, sampleRate: fs)
            stages[1].configure(gain: 10, bias: 0.2, couplingHz: 150, millerHz: 9000, blocking: 0.35, sampleRate: fs)
            stages[2].configure(gain: 7, bias: 0.22, couplingHz: 80, millerHz: 7000, blocking: 0.3, sampleRate: fs)
            stages[3].configure(gain: 2.5, bias: 0.3, couplingHz: 40, millerHz: 8000, blocking: 0.2, sampleRate: fs)
            interstage.set(.peak, freq: 850, q: 0.9, gainDB: 4, sampleRate: fs)
            stack.set(.redChannel, treble: knob(3), middle: knob(2), bass: knob(1), sampleRate: fs)
            stackMakeup = 3
            post.set(.peak, freq: 4500, q: 1.5, gainDB: -3, sampleRate: fs)   // keeps it fizz-free
            power.configure(drive: 1.8, sag: 0.35, presenceDB: (knob(4) - 0.5) * 12, resonanceDB: (knob(5) - 0.5) * 12,
                            hiCutHz: 8000, sampleRate: fs)
            preGain.target = dbToGain(Float(-4 + gain * 28))
            outGain.target = dbToGain(-9)
            cathodeFollower = true
            springMix = 0
        default: // Rectified: Gain, Treble, Mid, Bass, Presence, Mode
            let gain = knob(0)
            let modern = v[5] < 0.5
            inputHP.set(.highpass, freq: 50, q: 0.7, sampleRate: fs)
            bright.set(.highShelf, freq: 1800, q: 0.6, gainDB: 3, sampleRate: fs)
            tight.set(.highpass, freq: modern ? 100 : 140, q: 0.7, sampleRate: fs)
            stageCount = 4
            stages[0].configure(gain: 1, bias: 0.22, couplingHz: 40, millerHz: 13000, blocking: 0.2, sampleRate: fs)
            stages[1].configure(gain: 9, bias: 0.2, couplingHz: 100, millerHz: 8500, blocking: 0.3, sampleRate: fs)
            stages[2].configure(gain: 7, bias: 0.25, couplingHz: 60, millerHz: 6500, blocking: 0.3, sampleRate: fs)
            stages[3].configure(gain: 2.5, bias: 0.3, couplingHz: 30, millerHz: 7500, blocking: 0.2, sampleRate: fs)
            interstage.set(.peak, freq: 800, q: 0.8, gainDB: modern ? 0 : 3, sampleRate: fs)
            stack.set(.rectified, treble: knob(1), middle: knob(2), bass: knob(3), sampleRate: fs)
            stackMakeup = 3
            post.set(.peak, freq: 650, q: 0.8, gainDB: modern ? -5 : 1, sampleRate: fs)
            // Tube-rectifier sag: the supply droops on big chords.
            power.configure(drive: modern ? 2.2 : 1.6, sag: modern ? 0.8 : 0.5, presenceDB: (knob(4) - 0.5) * 12,
                            resonanceDB: modern ? 4 : 2, hiCutHz: 8000, sampleRate: fs)
            preGain.target = dbToGain(Float(-4 + gain * 27))
            outGain.target = dbToGain(-9)
            cathodeFollower = true
            springMix = 0
        }
        if switched { reset() }
    }

    @inline(__always)
    func process(_ x: Float) -> Float {
        var s = bright.process(inputHP.process(x)) * preGain.next()
        s = stages[0].process(s)
        s = tight.process(s)
        for i in 1..<stageCount { s = stages[i].process(s) }
        s = interstage.process(s)
        if cathodeFollower { s = s > 0.8 ? 0.8 + (s - 0.8) / (1 + 4 * (s - 0.8)) : s }
        s = stack.process(s) * stackMakeup
        if springMix > 0 { s += springMix * spring.process(s) }
        s = post.process(s)
        return power.process(s) * outGain.next()
    }
}

/// The boost and overdrive pedals.
final class DrivePedal {
    private let sampleRate: Double
    private var model = -1
    private var values = SIMD8<Float>(repeating: -1)
    private var inHP = OnePole()
    private var clipHP = OnePole()
    private var toneLP = OnePole()
    private var shelf = Biquad()
    private var gain: Float = 1
    private var out = Smoothed(1)
    private var dc = DCBlocker()

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        out.set(time: 0.02, sampleRate: sampleRate)
        dc.set(cutoff: 10, sampleRate: sampleRate)
    }

    func reset() { inHP.z = 0; clipHP.z = 0; toneLP.z = 0; shelf.reset(); out.snap(); dc.x1 = 0; dc.y1 = 0 }

    func configure(model newModel: Int, values v: SIMD8<Float>) {
        guard newModel != model || v != values else { return }
        let switched = newModel != model
        model = newModel; values = v
        let fs = sampleRate
        func knob(_ i: Int) -> Double { Double(v[i]) / 10 }
        switch newModel {
        case 0: // Clean boost: Boost, Bright
            inHP.setLowpass(25, sampleRate: fs)
            shelf.set(.highShelf, freq: 2500, q: 0.6, gainDB: knob(1) * 8, sampleRate: fs)
            gain = 1
            out.target = dbToGain(Float(knob(0) * 20))
        case 1: // Green mid drive: Drive, Tone, Level
            inHP.setLowpass(110, sampleRate: fs)
            clipHP.setLowpass(720, sampleRate: fs)
            gain = Float(1 + (51 + 500 * knob(0) * knob(0)) / 4.7)
            toneLP.setLowpass(700 * pow(14, knob(1)), sampleRate: fs)
            out.target = dbToGain(Float(-16 + knob(2) * 20))
        default: // Transparent: Gain, Treble, Output
            inHP.setLowpass(40, sampleRate: fs)
            gain = Float(1 + knob(0) * 14)
            shelf.set(.highShelf, freq: 2000, q: 0.6, gainDB: (knob(1) - 0.5) * 12, sampleRate: fs)
            out.target = dbToGain(Float(-14 + knob(2) * 18))
        }
        if switched { reset() }
    }

    @inline(__always)
    func process(_ x: Float) -> Float {
        let s = inHP.highpass(x)
        switch model {
        case 0:
            let y = shelf.process(s) * out.next()
            return 3 * tanhf(y / 3)    // op-amp rails
        case 1:
            // The low end passes clean; highs above ~720 Hz are amplified into the diodes.
            let clipped = diodeClip(clipHP.highpass(s) * gain, 0.45)
            return dc.process(toneLP.lowpass(s + clipped)) * out.next()
        default:
            let t = Float(values[0] / 10)
            let dirty = diodeClip(s * gain, 0.35) + 0.15 * diodeClip(s * gain * 0.5, 0.2)
            let y = s * (1.2 - t) + dirty * (0.4 + t)
            return dc.process(shelf.process(y)) * out.next()
        }
    }
}
