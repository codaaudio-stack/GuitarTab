import Foundation

/// Builds speaker-cabinet impulse responses from a description of the cab, the speaker and
/// the mic: low resonance, cone breakup peaks, the steep top-end roll-off, mic position
/// (cap = bright, edge = warm), distance (proximity bass and a floor bounce) and some room.
/// The IR is minimum phase, so it adds no latency. Players can also load their own IRs.
public enum CabinetDesigner {
    struct Voice {
        var resonance: Double          // Hz
        var resonanceQ: Double
        var rollOff: Double            // Hz, at the cap
        var bumps: [(freq: Double, db: Double, q: Double)]
        var seed: UInt64
        var openBack: Bool
    }

    static func voice(_ model: Int) -> Voice {
        switch model {
        case 0: // 2×12 open back, alnico American
            return Voice(resonance: 95, resonanceQ: 0.85, rollOff: 5400,
                         bumps: [(2900, 3, 1.0), (5000, 2, 2.0), (1000, -1.5, 1.0), (180, 1, 1.2)], seed: 11, openBack: true)
        case 1: // 1×12 open back, ceramic
            return Voice(resonance: 110, resonanceQ: 0.9, rollOff: 4600,
                         bumps: [(550, 3, 1.2), (2500, 2.5, 1.5), (4200, -2, 2), (1200, -1, 1.5)], seed: 12, openBack: true)
        case 2: // 4×12 greenback-style
            return Voice(resonance: 88, resonanceQ: 1.3, rollOff: 4200,
                         bumps: [(1800, 3, 1.0), (3000, 1.5, 1.5), (400, 1, 1.0), (4200, -3, 2), (120, 1.5, 1.2)], seed: 13, openBack: false)
        case 3: // 4×12 British 30 W
            return Voice(resonance: 85, resonanceQ: 1.4, rollOff: 4700,
                         bumps: [(2500, 5, 1.2), (4200, 3, 2.0), (1100, -2.5, 1.5), (200, 1, 1.0)], seed: 14, openBack: false)
        default: // 4×12 oversize rectifier
            return Voice(resonance: 75, resonanceQ: 1.5, rollOff: 4500,
                         bumps: [(2400, 4.5, 1.2), (4200, 2.5, 2.0), (900, -2, 1.3), (120, 1.5, 1.0)], seed: 15, openBack: false)
        }
    }

    /// - Parameters: knob values 0…10 for mic distance, mic position and room.
    public static func impulseResponse(model: Int, distance: Double, position: Double, room: Double, sampleRate: Double) -> [Float] {
        let v = voice(model)
        let n = 8192
        let length = min(n / 2, Int(0.045 * sampleRate).nextPowerOfTwo)
        let fft = FFT(size: n)
        let pos = min(max(position, 0), 10) / 10
        let dist = min(max(distance, 0), 10) / 10
        let fc = v.rollOff * (1.35 - 0.7 * pos)
        let presenceScale = 1.2 - 0.6 * pos
        var rng = SplitMix(seed: v.seed)
        var ripple: [(Double, Double, Double)] = []
        for _ in 0..<8 {
            ripple.append((700 * pow(8.5, rng.unit()), (rng.unit() - 0.5) * 2.4, 2 + rng.unit() * 4))
        }

        func bump(_ f: Double, _ center: Double, _ db: Double, _ q: Double) -> Double {
            let x = log2(f / center) * q * 2
            return db * exp(-x * x)
        }

        // Log-magnitude spectrum.
        var re = [Float](repeating: 0, count: n), im = [Float](repeating: 0, count: n)
        var logMag = [Double](repeating: 0, count: n / 2 + 1)
        for k in 0...n / 2 {
            let f = max(Double(k) * sampleRate / Double(n), 1)
            let r = f / v.resonance
            var db = 20 * log10(r * r / sqrt(pow(1 - r * r, 2) + pow(r / v.resonanceQ, 2)))
            if v.openBack { db -= 3 * max(0, 1 - f / 160) }       // open backs leak low end
            db -= 10 * log10(1 + pow(f / fc, 8))                   // cone roll-off, 24 dB/oct
            db -= 10 * log10(1 + pow(f / (fc * 1.5), 6))           // and steeper still above
            for b in v.bumps {
                db += bump(f, b.freq, b.db * (b.freq > 1500 ? presenceScale : 1), b.q)
            }
            for r in ripple { db += bump(f, r.0, r.1, r.2) }
            db += (3 - 6 * dist) / (1 + pow(f / 180, 2))           // proximity effect
            logMag[k] = max(db, -120) / 20 * log(10)              // natural log of magnitude
        }
        // Normalise: average 200 Hz – 4 kHz level to 0 dB.
        var sum = 0.0, count = 0.0
        for k in 0...n / 2 {
            let f = Double(k) * sampleRate / Double(n)
            if f >= 200 && f <= 4000 { sum += logMag[k]; count += 1 }
        }
        let offset = sum / max(count, 1)
        for k in 0...n / 2 { logMag[k] -= offset }

        // Real cepstrum, folded to minimum phase.
        for k in 0..<n {
            let kk = k <= n / 2 ? k : n - k
            re[k] = Float(logMag[kk]); im[k] = 0
        }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.inverse(r.baseAddress!, i.baseAddress!) } }
        for k in 0..<n { re[k] /= Float(n); im[k] = 0 }
        for k in 1..<n / 2 { re[k] *= 2 }
        for k in (n / 2 + 1)..<n { re[k] = 0 }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.forward(r.baseAddress!, i.baseAddress!) } }
        for k in 0..<n {
            let m = exp(Double(re[k]))
            let p = Double(im[k])
            re[k] = Float(m * cos(p)); im[k] = Float(m * sin(p))
        }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.inverse(r.baseAddress!, i.baseAddress!) } }
        var ir = (0..<length).map { re[$0] / Float(n) }

        // Floor bounce and room: a few delayed, darker copies.
        let roomAmount = min(max(room, 0), 10) / 10
        let direct = ir
        func addCopy(delayMs: Double, gain: Double, smooth: Int) {
            let d = Int(delayMs * sampleRate / 1000)
            guard d < length else { return }
            var acc: Float = 0
            for i in 0..<(length - d) {
                acc += (direct[i] - acc) / Float(max(smooth, 1))
                ir[i + d] += Float(gain) * acc
            }
        }
        addCopy(delayMs: 0.4 + dist * 2.2, gain: -0.25 - 0.2 * dist, smooth: 2)
        if roomAmount > 0 {
            var rr = SplitMix(seed: v.seed &+ 99)
            for j in 0..<10 {
                let t = 3 + Double(j) * 3.4 + rr.unit() * 2
                addCopy(delayMs: t, gain: roomAmount * 0.22 * exp(-t / 18) * (rr.unit() > 0.5 ? 1 : -1), smooth: 3 + j)
            }
        }
        // Fade the tail.
        let fadeStart = length * 3 / 4
        for i in fadeStart..<length {
            let x = Double(i - fadeStart) / Double(length - fadeStart)
            ir[i] *= Float(0.5 + 0.5 * cos(Double.pi * x))
        }
        return ir
    }
}

/// Zero-latency convolution: the first block of taps runs directly, the rest through a
/// uniformly partitioned FFT (overlap-save). IRs can be swapped from another thread; the
/// audio thread picks the new one up at a block boundary without blocking.
public final class Convolver: @unchecked Sendable {
    public let block = 64
    public let maxLength: Int
    private let fftSize: Int
    private let partitions: Int
    private let fft: FFT
    // Two banks of partition spectra (index 0 holds the direct-form head taps).
    private var bankRe: [UnsafeMutablePointer<Float>]
    private var bankIm: [UnsafeMutablePointer<Float>]
    private var heads: [UnsafeMutablePointer<Float>]
    private var bankPartitions = [0, 0]
    private var active = 0
    private var pendingSwap = false
    private let lock = NSLock()

    // Streaming state.
    private let fdlRe: UnsafeMutablePointer<Float>   // frequency-domain delay line
    private let fdlIm: UnsafeMutablePointer<Float>
    private var fdlPos = 0
    private let history: UnsafeMutablePointer<Float> // last `block` inputs, doubled
    private var histPos = 0
    private let current: UnsafeMutablePointer<Float> // [previous block, current block]
    private var fill = 0
    private let tail: UnsafeMutablePointer<Float>    // tail output for the current block
    private let workRe: UnsafeMutablePointer<Float>
    private let workIm: UnsafeMutablePointer<Float>
    private let accRe: UnsafeMutablePointer<Float>
    private let accIm: UnsafeMutablePointer<Float>

    public init(maxLength: Int = 8192) {
        self.maxLength = maxLength
        fftSize = block * 2
        partitions = (maxLength + block - 1) / block
        fft = FFT(size: fftSize)
        func alloc(_ n: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
        }
        bankRe = [alloc(partitions * fftSize), alloc(partitions * fftSize)]
        bankIm = [alloc(partitions * fftSize), alloc(partitions * fftSize)]
        heads = [alloc(block), alloc(block)]
        fdlRe = alloc(partitions * fftSize)
        fdlIm = alloc(partitions * fftSize)
        history = alloc(block * 2)
        current = alloc(fftSize)
        tail = alloc(block)
        workRe = alloc(fftSize); workIm = alloc(fftSize)
        accRe = alloc(fftSize); accIm = alloc(fftSize)
        heads[0][0] = 1   // pass-through until an IR arrives
        heads[1][0] = 1
    }

    deinit {
        for p in bankRe + bankIm + heads { p.deallocate() }
        for p in [fdlRe, fdlIm, history, current, tail, workRe, workIm, accRe, accIm] { p.deallocate() }
    }

    /// Loads an impulse response. Safe to call from any thread except the audio thread.
    public func setImpulseResponse(_ ir: [Float]) {
        let taps = min(ir.count, maxLength)
        let count = taps <= block ? 0 : (taps - block + block - 1) / block
        var headTmp = [Float](repeating: 0, count: block)
        for i in 0..<min(block, taps) { headTmp[i] = ir[i] }
        var specRe = [Float](repeating: 0, count: max(count, 1) * fftSize)
        var specIm = specRe
        var re = [Float](repeating: 0, count: fftSize), im = re
        for p in 0..<count {
            for i in 0..<fftSize { re[i] = 0; im[i] = 0 }
            let start = block + p * block
            for i in 0..<block where start + i < taps { re[i] = ir[start + i] }
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in fft.forward(r.baseAddress!, m.baseAddress!) } }
            for i in 0..<fftSize { specRe[p * fftSize + i] = re[i]; specIm[p * fftSize + i] = im[i] }
        }
        lock.lock()
        let target = pendingSwap ? 1 - active : 1 - active
        heads[target].update(from: headTmp, count: block)
        specRe.withUnsafeBufferPointer { bankRe[target].update(from: $0.baseAddress!, count: count * fftSize) }
        specIm.withUnsafeBufferPointer { bankIm[target].update(from: $0.baseAddress!, count: count * fftSize) }
        bankPartitions[target] = count
        pendingSwap = true
        lock.unlock()
    }

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        fdlRe.update(repeating: 0, count: partitions * fftSize)
        fdlIm.update(repeating: 0, count: partitions * fftSize)
        history.update(repeating: 0, count: block * 2)
        current.update(repeating: 0, count: fftSize)
        tail.update(repeating: 0, count: block)
        fill = 0; fdlPos = 0; histPos = 0
    }

    /// Real-time safe. In-place is allowed.
    public func process(_ input: UnsafePointer<Float>, _ output: UnsafeMutablePointer<Float>, count: Int) {
        for n in 0..<count {
            let x = input[n]
            // Direct-form head.
            histPos = histPos == 0 ? block - 1 : histPos - 1
            history[histPos] = x
            history[histPos + block] = x
            let h = heads[active]
            let w = history + histPos
            var y: Float = 0
            for k in 0..<block { y += h[k] * w[k] }
            current[block + fill] = x
            output[n] = y + tail[fill]
            fill += 1
            if fill == block { blockDone() }
        }
    }

    private func blockDone() {
        fill = 0
        if pendingSwap, lock.try() {
            if pendingSwap { active = 1 - active; pendingSwap = false }
            lock.unlock()
        }
        // Spectrum of [previous block, this block] into the delay line.
        for i in 0..<fftSize { workRe[i] = current[i]; workIm[i] = 0 }
        fft.forward(workRe, workIm)
        fdlPos = fdlPos == 0 ? partitions - 1 : fdlPos - 1
        (fdlRe + fdlPos * fftSize).update(from: workRe, count: fftSize)
        (fdlIm + fdlPos * fftSize).update(from: workIm, count: fftSize)
        // Slide: this block becomes "previous".
        (current).update(from: current + block, count: block)

        let count = bankPartitions[active]
        accRe.update(repeating: 0, count: fftSize)
        accIm.update(repeating: 0, count: fftSize)
        let hr = bankRe[active], hi = bankIm[active]
        // Partition p (taps block·(p+1)…) pairs with the input block p blocks ago.
        for p in 0..<count {
            let slot = (fdlPos + p) % partitions
            let xr = fdlRe + slot * fftSize, xi = fdlIm + slot * fftSize
            let cr = hr + p * fftSize, ci = hi + p * fftSize
            for i in 0..<fftSize {
                accRe[i] += xr[i] * cr[i] - xi[i] * ci[i]
                accIm[i] += xr[i] * ci[i] + xi[i] * cr[i]
            }
        }
        fft.inverse(accRe, accIm)
        let scale = 1 / Float(fftSize)
        for i in 0..<block { tail[i] = accRe[block + i] * scale }
    }
}
