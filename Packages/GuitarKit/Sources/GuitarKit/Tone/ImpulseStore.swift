import Foundation

/// Impulse responses the player loaded, decoded to mono, by id. The app fills it (it reads the
/// files); the tone chain reads it when a preset puts an IR in one of the cab's two slots.
public final class ImpulseStore: @unchecked Sendable {
    public static let shared = ImpulseStore()

    public struct Impulse: Sendable {
        public let samples: [Float]
        public let sampleRate: Double
        public init(samples: [Float], sampleRate: Double) { self.samples = samples; self.sampleRate = sampleRate }
    }

    private let lock = NSLock()
    private var items: [UUID: Impulse] = [:]
    /// Bumped on every change, so the chain knows to rebuild its IR.
    public private(set) var version = 0

    public func set(_ id: UUID, _ impulse: Impulse?) {
        lock.lock(); defer { lock.unlock() }
        items[id] = impulse
        version += 1
    }

    public func get(_ id: UUID) -> Impulse? {
        lock.lock(); defer { lock.unlock() }
        return items[id]
    }

    public var currentVersion: Int {
        lock.lock(); defer { lock.unlock() }
        return version
    }

    /// One slot of the blend: which IR, its level, a fine delay and a polarity flip.
    public struct Slot {
        public var id: UUID?
        public var gainDB: Double = 0
        public var delayMs: Double = 0
        public var invert = false
        public init(id: UUID?, gainDB: Double = 0, delayMs: Double = 0, invert: Bool = false) {
            self.id = id; self.gainDB = gainDB; self.delayMs = delayMs; self.invert = invert
        }
    }

    /// The slots blended into one response at `sampleRate`: each slot resampled and scaled to
    /// the same loudness (unit energy), then set to its level. Summing IRs is exactly what two
    /// cabinets or mics playing at once sound like, so one convolver does both.
    /// - Parameter align: shift every slot so its first arrival lines up with the first slot's,
    ///   so IRs from different packs (with different silence before the hit) don't comb-filter.
    public func blend(_ slots: [Slot], align: Bool = true, sampleRate: Double, maxLength: Int) -> [Float]? {
        var loaded: [(slot: Slot, x: [Float])] = []
        for slot in slots {
            guard let id = slot.id, let ir = get(id), !ir.samples.isEmpty else { continue }
            loaded.append((slot, Self.resample(ir.samples, from: ir.sampleRate, to: sampleRate)))
        }
        guard !loaded.isEmpty else { return nil }
        let reference = Self.onset(loaded[0].x)
        var out = [Float]()
        for (slot, raw) in loaded {
            var x = raw
            // Line up the first arrival, then apply the slot's own nudge (fractional samples).
            var shift = slot.delayMs / 1000 * sampleRate
            if align && loaded.count > 1 { shift += Double(reference - Self.onset(raw)) }
            x = Self.shifted(x, by: shift)
            if x.count > maxLength { x.removeLast(x.count - maxLength) }
            let energy = x.reduce(0) { $0 + $1 * $1 }
            guard energy > 0 else { continue }
            // A typical cab IR at unit energy is about as loud as the built-in cabs.
            var gain = Float(pow(10, slot.gainDB / 20)) * 0.5 / energy.squareRoot()
            if slot.invert { gain = -gain }
            if out.count < x.count { out += [Float](repeating: 0, count: x.count - out.count) }
            for i in x.indices { out[i] += x[i] * gain }
        }
        guard !out.isEmpty else { return nil }
        // Fade the last few milliseconds so a cut-short IR doesn't click.
        let fade = min(out.count, Int(sampleRate * 0.003))
        for i in 0..<fade { out[out.count - fade + i] *= Float(fade - i) / Float(fade) }
        return out
    }

    /// Index of the first arrival: the first sample within 12 dB of the peak.
    static func onset(_ x: [Float]) -> Int {
        let peak = x.reduce(0) { max($0, abs($1)) }
        guard peak > 0 else { return 0 }
        return x.firstIndex { abs($0) >= peak * 0.25 } ?? 0
    }

    /// Delays (positive) or advances (negative) by a fractional number of samples.
    static func shifted(_ x: [Float], by samples: Double) -> [Float] {
        guard abs(samples) > 0.001 else { return x }
        let whole = Int(floor(samples)), frac = Float(samples - floor(samples))
        let n = x.count + max(0, whole + 1)
        var y = [Float](repeating: 0, count: max(n, 1))
        for i in y.indices {
            let j = i - whole
            let a = (j >= 0 && j < x.count) ? x[j] : 0
            let b = (j - 1 >= 0 && j - 1 < x.count) ? x[j - 1] : 0
            y[i] = a * (1 - frac) + b * frac
        }
        return y
    }

    /// Windowed-sinc resampling, good enough to keep a cab's top end intact.
    static func resample(_ x: [Float], from: Double, to: Double) -> [Float] {
        guard abs(from - to) > 0.5, from > 0, to > 0 else { return x }
        let ratio = to / from
        let n = Int((Double(x.count) * ratio).rounded())
        let cutoff = min(1, ratio)
        let half = 16
        var y = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / ratio
            let c = Int(t)
            var acc = 0.0
            for k in (c - half + 1)...(c + half) where k >= 0 && k < x.count {
                let d = t - Double(k)
                let s = d == 0 ? 1 : sin(.pi * d * cutoff) / (.pi * d * cutoff)
                let w = 0.5 + 0.5 * cos(.pi * d / Double(half))
                acc += Double(x[k]) * s * w * cutoff
            }
            y[i] = Float(acc)
        }
        return y
    }
}
