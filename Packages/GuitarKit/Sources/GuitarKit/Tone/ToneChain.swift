import Foundation

/// The listen-back chain: input level and gate, compressor, drive, amp, cab, delay, reverb
/// and output, processing the clean DI into stereo. Detection never sees this; it always
/// works on the clean input.
///
/// Threading: call `update(_:)` from the main thread whenever the preset changes; call
/// `process` from the audio thread. Parameters cross over through a try-lock, so the audio
/// thread never waits, and nothing on the audio path allocates.
public final class ToneChain: @unchecked Sendable {
    struct BlockParams: Equatable {
        var enabled = false
        var model = 0
        var values = SIMD8<Float>(repeating: 0)
        /// The cab's graphic EQ gains in dB (other blocks leave it at zero).
        var eq = SIMD16<Float>(repeating: 0)
    }

    /// Plain stored fields (no arrays), so copying it on the audio thread never allocates.
    struct Params: Equatable {
        var input = BlockParams(), comp = BlockParams(), drive = BlockParams(), amp = BlockParams()
        var cab = BlockParams(), delay = BlockParams(), reverb = BlockParams(), output = BlockParams()
        var tempo: Float = 120
        subscript(kind: ToneBlockKind) -> BlockParams {
            get {
                switch kind {
                case .input: return input
                case .comp: return comp
                case .drive: return drive
                case .amp: return amp
                case .cab: return cab
                case .delay: return delay
                case .reverb: return reverb
                case .output: return output
                }
            }
            set {
                switch kind {
                case .input: input = newValue
                case .comp: comp = newValue
                case .drive: drive = newValue
                case .amp: amp = newValue
                case .cab: cab = newValue
                case .delay: delay = newValue
                case .reverb: reverb = newValue
                case .output: output = newValue
                }
            }
        }
    }

    public let sampleRate: Double
    public let maxFrames: Int

    private let lock = NSLock()
    private var pending = Params()
    private var pendingVersion = 0
    private var liveVersion = -1
    private var live = Params()
    private var lastCab: (model: Int, values: SIMD8<Float>, irs: [UUID?], store: Int)?

    private let comp: Compressor
    private let drive: DrivePedal
    private let amp: AmpProcessor
    private let oversampler = Oversampler()
    /// Room for about half a second of a loaded IR at 48 kHz; built-in cabs use far less.
    private let cab = Convolver(maxLength: 24576)
    private let delay: DelayProcessor
    private let spring: SpringTank
    private let fdn: FDNReverb
    /// The cab's 12-band graphic EQ; bands at 0 dB are skipped.
    private var eqBands = [Biquad](repeating: Biquad(), count: ToneCatalog.cabEQBands.count)
    private var eqActive = [Bool](repeating: false, count: ToneCatalog.cabEQBands.count)
    private var eqAny = false

    private var inGain = Smoothed(1)
    private var outGain = Smoothed(1)
    private var compMix = Smoothed(0)
    private var driveMix = Smoothed(0)
    private var delayIn = Smoothed(0)
    private var springIn = Smoothed(0)
    private var fdnIn = Smoothed(0)
    private var springMix: Float = 0.25
    private var gateThreshold: Float = 0
    private var gateEnv: Float = 0
    private var gateGain: Float = 1
    private var gateHold = 0
    private let gateAttack: Float
    private let gateRelease: Float
    private let gateEnvRelease: Float

    private let mono: UnsafeMutablePointer<Float>
    private let high: UnsafeMutablePointer<Float>
    private let chunk = 256

    public init(sampleRate: Double, maxFrames: Int = 4096) {
        self.sampleRate = sampleRate
        self.maxFrames = maxFrames
        let hi = sampleRate * Double(Oversampler.factor)
        comp = Compressor(sampleRate: sampleRate)
        drive = DrivePedal(sampleRate: hi)
        amp = AmpProcessor(sampleRate: hi)
        delay = DelayProcessor(sampleRate: sampleRate)
        spring = SpringTank(sampleRate: sampleRate)
        fdn = FDNReverb(sampleRate: sampleRate)
        mono = .allocate(capacity: 256)
        high = .allocate(capacity: 256 * Oversampler.factor)
        gateAttack = Float(1 - exp(-1 / (0.001 * sampleRate)))
        gateRelease = Float(1 - exp(-1 / (0.06 * sampleRate)))
        gateEnvRelease = Float(1 - exp(-1 / (0.03 * sampleRate)))
        for s in [\ToneChain.inGain, \.outGain, \.compMix, \.driveMix, \.delayIn, \.springIn, \.fdnIn] {
            self[keyPath: s].set(time: 0.02, sampleRate: sampleRate)
        }
        update(TonePreset.studioClean)
    }

    deinit { mono.deallocate(); high.deallocate() }

    /// Total processing delay added by the chain, in samples (from the oversampler).
    public var latencySamples: Int { oversampler.latencyBaseSamples }

    /// Applies a preset. Call from any thread except the audio thread.
    public func update(_ preset: TonePreset) {
        var p = Params()
        p.tempo = Float(preset.tempo)
        for kind in ToneBlockKind.allCases {
            let block = preset[kind]
            let model = ToneCatalog.model(kind, id: block.modelID)
            var values = SIMD8<Float>(repeating: 0)
            var eq = SIMD16<Float>(repeating: 0)
            var slot = 0
            for param in model.parameters {
                let v = Float(block.value(kind, param.id))
                if param.isEQBand, let band = Int(param.id.dropFirst(2)), band < 16 {
                    eq[band] = v
                } else if slot < 8 {
                    values[slot] = v
                    slot += 1
                }
            }
            p[kind] = BlockParams(enabled: kind.canBypass ? block.enabled : true,
                                  model: ToneCatalog.modelIndex(kind, id: block.modelID), values: values, eq: eq)
        }
        // Cabinet IRs are designed (or blended from the player's files) here, off the audio thread.
        let c = p[.cab]
        let irs = [preset.ir(0), preset.ir(1)]
        let store = ImpulseStore.shared.currentVersion
        if lastCab == nil || lastCab!.model != c.model || lastCab!.values != c.values || lastCab!.irs != irs || lastCab!.store != store {
            lastCab = (c.model, c.values, irs, store)
            if preset[.cab].modelID == ToneCatalog.irLoaderID {
                // Levels are the model's first two values; an empty loader passes the amp through.
                // Values, in model order: level 1, level 2, delay 2, auto-align, invert 2.
                let blended = ImpulseStore.shared.blend(
                    [.init(id: irs[0], gainDB: Double(c.values[0])),
                     .init(id: irs[1], gainDB: Double(c.values[1]), delayMs: Double(c.values[2]), invert: c.values[4] >= 0.5)],
                    align: c.values[3] >= 0.5, sampleRate: sampleRate, maxLength: cab.maxLength)
                cab.setImpulseResponse(blended ?? [0.5])
            } else {
                cab.setImpulseResponse(CabinetDesigner.impulseResponse(model: c.model, distance: Double(c.values[0]),
                                                                       position: Double(c.values[1]), room: Double(c.values[2]),
                                                                       sampleRate: sampleRate))
            }
        }
        lock.lock()
        pending = p
        pendingVersion += 1
        lock.unlock()
    }

    /// Clears tails and filter states (for example after the input device changes).
    public func reset() {
        comp.reset(); drive.reset(); amp.reset(); oversampler.reset(); cab.reset()
        delay.reset(); spring.reset(); fdn.reset()
    }

    private func applyPending() {
        guard lock.try() else { return }
        if pendingVersion != liveVersion {
            live = pending
            liveVersion = pendingVersion
            lock.unlock()
            configure()
        } else {
            lock.unlock()
        }
    }

    private func configure() {
        let input = live[.input]
        inGain.target = dbToGain(input.values[0])
        gateThreshold = input.values[1] <= -95.5 ? 0 : dbToGain(input.values[1])
        let c = live[.comp]
        comp.configure(model: c.model, values: c.values)
        compMix.target = c.enabled ? 1 : 0
        let d = live[.drive]
        drive.configure(model: d.model, values: d.values)
        driveMix.target = d.enabled ? 1 : 0
        let cabEQ = live[.cab].eq
        eqAny = false
        for (i, f) in ToneCatalog.cabEQBands.enumerated() {
            let g = Double(cabEQ[i])
            eqActive[i] = abs(g) > 0.05
            if eqActive[i] {
                eqAny = true
                eqBands[i].set(.peak, freq: f, q: 1.6, gainDB: g, sampleRate: sampleRate)
            } else {
                eqBands[i].reset()
            }
        }
        let a = live[.amp]
        amp.configure(model: a.model, values: a.values)
        let dl = live[.delay]
        delay.configure(model: dl.model, values: dl.values, tempo: live.tempo)
        delayIn.target = dl.enabled ? 1 : 0
        let r = live[.reverb]
        if r.model == 0 {
            spring.dwell = 0.6 + r.values[0] * 0.45
            spring.decay = 0.68 + r.values[0] * 0.02
            springMix = r.values[1] / 100
            springIn.target = r.enabled ? 1 : 0
            fdnIn.target = 0
        } else {
            fdn.configure(model: r.model, values: r.values)
            springIn.target = 0
            fdnIn.target = r.enabled ? 1 : 0
        }
        outGain.target = dbToGain(live[.output].values[0])
    }

    /// Processes the clean DI into stereo. Real-time safe.
    public func process(_ input: UnsafePointer<Float>, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        applyPending()
        var done = 0
        while done < frames {
            let n = min(chunk, frames - done)
            processChunk(input + done, left + done, right + done, n)
            done += n
        }
    }

    private func processChunk(_ input: UnsafePointer<Float>, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        // Input level, noise gate and compressor at the base rate.
        for i in 0..<n {
            var x = input[i] * inGain.next()
            if gateThreshold > 0 {
                let a = abs(x)
                gateEnv = a > gateEnv ? a : gateEnv + gateEnvRelease * (a - gateEnv)
                // 4 dB of hysteresis and a 50 ms hold, so notes don't chatter as they fade.
                if gateEnv > gateThreshold { gateHold = Int(sampleRate * 0.05) }
                let open = gateHold > 0 || gateEnv > gateThreshold * 1.58
                if gateHold > 0 { gateHold -= 1 }
                let target: Float = open ? 1 : 0
                gateGain += (target > gateGain ? gateAttack : gateRelease) * (target - gateGain)
                x *= gateGain
            }
            let m = compMix.next()
            if m > 0.0001 { x += m * (comp.process(x) - x) } else { _ = comp.process(x) }
            mono[i] = x
        }
        // Drive and amp at 4×.
        oversampler.up(mono, count: n, into: high)
        let hn = n * Oversampler.factor
        var dm = driveMix.value
        let dTarget = driveMix.target
        let dStep = (dTarget - dm) / Float(hn)
        for i in 0..<hn {
            var s = high[i]
            if dm > 0.0001 || dTarget > 0 { s += dm * (drive.process(s) - s) }
            dm += dStep
            high[i] = amp.process(s)
        }
        driveMix.value = dTarget
        oversampler.down(high, count: n, into: mono)
        // Cabinet.
        cab.process(mono, mono, count: n)
        if eqAny {
            for i in 0..<n {
                var x = mono[i]
                for b in 0..<eqBands.count where eqActive[b] { x = eqBands[b].process(x) }
                mono[i] = x
            }
        }
        // Delay, reverb, output.
        for i in 0..<n {
            let dry = mono[i]
            var l = dry, r = dry
            delay.process(dry * delayIn.next(), &l, &r)
            let sIn = springIn.next()
            if sIn > 0.0001 || springMix > 0 {
                let wet = spring.process(0.5 * (l + r) * sIn) * springMix * 1.6
                l += wet; r += wet
            }
            let fIn = fdnIn.next()
            fdn.process(0.5 * (l + r) * fIn, &l, &r)
            let g = outGain.next()
            left[i] = safety(l * g)
            right[i] = safety(r * g)
        }
    }

    /// Soft ceiling just under full scale, so nothing harsh reaches the speakers.
    @inline(__always) private func safety(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.8 else { return x }
        let over = a - 0.8
        let y = 0.8 + 0.19 * tanhf(over / 0.19)
        return x < 0 ? -y : y
    }

    /// Renders a whole buffer offline (tests and previews).
    public func render(_ input: [Float]) -> (left: [Float], right: [Float]) {
        var l = [Float](repeating: 0, count: input.count), r = l
        input.withUnsafeBufferPointer { inp in
            l.withUnsafeMutableBufferPointer { lb in
                r.withUnsafeMutableBufferPointer { rb in
                    var i = 0
                    while i < input.count {
                        let n = min(512, input.count - i)
                        process(inp.baseAddress! + i, left: lb.baseAddress! + i, right: rb.baseAddress! + i, frames: n)
                        i += n
                    }
                }
            }
        }
        return (l, r)
    }
}
