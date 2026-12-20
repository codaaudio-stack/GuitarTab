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

    /// The two slots blended into one response at `sampleRate`: each slot resampled, scaled to
    /// the same loudness (unit energy), then set to its level. Summing IRs is exactly what two
    /// cabinets or mics playing at once sound like, so one convolver does both.
    public func blend(_ slots: [(id: UUID?, gainDB: Double)], sampleRate: Double, maxLength: Int) -> [Float]? {
        var out = [Float]()
        for slot in slots {
            guard let id = slot.id, let ir = get(id), !ir.samples.isEmpty else { continue }
            var x = Self.resample(ir.samples, from: ir.sampleRate, to: sampleRate)
            if x.count > maxLength { x.removeLast(x.count - maxLength) }
            let energy = x.reduce(0) { $0 + $1 * $1 }
            guard energy > 0 else { continue }
            // A typical cab IR at unit energy is about as loud as the built-in cabs.
            let gain = Float(pow(10, slot.gainDB / 20)) * 0.5 / energy.squareRoot()
            if out.count < x.count { out += [Float](repeating: 0, count: x.count - out.count) }
            for i in x.indices { out[i] += x[i] * gain }
        }
        guard !out.isEmpty else { return nil }
        // Fade the last few milliseconds so a cut-short IR doesn't click.
        let fade = min(out.count, Int(sampleRate * 0.003))
        for i in 0..<fade { out[out.count - fade + i] *= Float(fade - i) / Float(fade) }
        return out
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
