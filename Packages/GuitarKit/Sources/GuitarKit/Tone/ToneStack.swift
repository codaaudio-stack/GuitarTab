import Foundation

/// The passive treble-middle-bass tone stack found in American and British tube amps,
/// modelled from its circuit (Yeh and Smith, "Discretization of the '59 Fender Bassman
/// tone stack", DAFx 2006). The knobs interact the way the real ones do because the
/// coefficients come straight from the component values.
struct ToneStack {
    struct Components {
        var c1: Double, c2: Double, c3: Double
        var r1: Double, r2: Double, r3: Double, r4: Double

        /// American black-panel (AB763 style): 250 pF, 0.1 µF, 0.047 µF, 250 k treble,
        /// 250 k bass, 10 k middle, 100 k slope.
        static let blackface = Components(c1: 250e-12, c2: 100e-9, c3: 47e-9, r1: 250e3, r2: 250e3, r3: 10e3, r4: 100e3)
        /// British plexi / JCM style.
        static let british = Components(c1: 470e-12, c2: 22e-9, c3: 22e-9, r1: 220e3, r2: 1e6, r3: 22e3, r4: 33e3)
        /// German high-gain voicing: British topology with a darker treble cap.
        static let german = Components(c1: 680e-12, c2: 22e-9, c3: 22e-9, r1: 250e3, r2: 1e6, r3: 25e3, r4: 39e3)
        /// The American high-gain lead channel.
        static let redChannel = Components(c1: 250e-12, c2: 47e-9, c3: 22e-9, r1: 250e3, r2: 1e6, r3: 25e3, r4: 47e3)
        /// Rectifier-style stack.
        static let rectified = Components(c1: 500e-12, c2: 22e-9, c3: 22e-9, r1: 250e3, r2: 1e6, r3: 25e3, r4: 47e3)
    }

    private var b = (Float(0), Float(0), Float(0), Float(0))
    private var a = (Float(0), Float(0), Float(0))
    private var z = (Float(0), Float(0), Float(0))

    /// Knob positions run 0…1. The bass pot is audio taper, like the real one.
    mutating func set(_ c: Components, treble: Double, middle: Double, bass: Double, sampleRate: Double) {
        let t = min(max(treble, 0), 1)
        // In Yeh and Smith's equations m is the pot's resistance share on the other side.
        let m = min(max(middle, 0), 1)
        let l = exp((min(max(bass, 0), 1) - 1) * 3.4)
        let (c1, c2, c3, r1, r2, r3, r4) = (c.c1, c.c2, c.c3, c.r1, c.r2, c.r3, c.r4)

        let b1 = t * c1 * r1 + m * c3 * r3 + l * (c1 * r2 + c2 * r2) + (c1 * r3 + c2 * r3)
        var b2 = t * (c1 * c2 * r1 * r4 + c1 * c3 * r1 * r4)
        b2 -= m * m * (c1 * c3 * r3 * r3 + c2 * c3 * r3 * r3)
        b2 += m * (c1 * c3 * r1 * r3 + c1 * c3 * r3 * r3 + c2 * c3 * r3 * r3)
        b2 += l * (c1 * c2 * r1 * r2 + c1 * c2 * r2 * r4 + c1 * c3 * r2 * r4)
        b2 += l * m * (c1 * c3 * r2 * r3 + c2 * c3 * r2 * r3)
        b2 += c1 * c2 * r1 * r3 + c1 * c2 * r3 * r4 + c1 * c3 * r3 * r4
        let k = c1 * c2 * c3
        var b3 = l * m * k * (r1 * r2 * r3 + r2 * r3 * r4)
        b3 -= m * m * k * (r1 * r3 * r3 + r3 * r3 * r4)
        b3 += m * k * (r1 * r3 * r3 + r3 * r3 * r4)
        b3 += t * k * r1 * r3 * r4 - t * m * k * r1 * r3 * r4 + t * l * k * r1 * r2 * r4

        let a0 = 1.0
        let a1 = (c1 * r1 + c1 * r3 + c2 * r3 + c2 * r4 + c3 * r4) + m * c3 * r3 + l * (c1 * r2 + c2 * r2)
        var a2 = m * (c1 * c3 * r1 * r3 - c2 * c3 * r3 * r4 + c1 * c3 * r3 * r3 + c2 * c3 * r3 * r3)
        a2 += l * m * (c1 * c3 * r2 * r3 + c2 * c3 * r2 * r3)
        a2 -= m * m * (c1 * c3 * r3 * r3 + c2 * c3 * r3 * r3)
        a2 += l * (c1 * c2 * r2 * r4 + c1 * c2 * r1 * r2 + c1 * c3 * r2 * r4 + c2 * c3 * r2 * r4)
        a2 += c1 * c2 * r1 * r4 + c1 * c3 * r1 * r4 + c1 * c2 * r3 * r4 + c1 * c2 * r1 * r3 + c1 * c3 * r3 * r4 + c2 * c3 * r3 * r4
        var a3 = l * m * k * (r1 * r2 * r3 + r2 * r3 * r4)
        a3 -= m * m * k * (r1 * r3 * r3 + r3 * r3 * r4)
        a3 += m * k * (r3 * r3 * r4 + r1 * r3 * r3 - r1 * r3 * r4)
        a3 += l * k * r1 * r2 * r4 + k * r1 * r3 * r4

        // Bilinear transform.
        let cc = 2 * sampleRate
        let c2s = cc * cc, c3s = c2s * cc
        let B0 = -b1 * cc - b2 * c2s - b3 * c3s
        let B1 = -b1 * cc + b2 * c2s + 3 * b3 * c3s
        let B2 = b1 * cc + b2 * c2s - 3 * b3 * c3s
        let B3 = b1 * cc - b2 * c2s + b3 * c3s
        let A0 = -a0 - a1 * cc - a2 * c2s - a3 * c3s
        let A1 = -3 * a0 - a1 * cc + a2 * c2s + 3 * a3 * c3s
        let A2 = -3 * a0 + a1 * cc + a2 * c2s - 3 * a3 * c3s
        let A3 = -a0 + a1 * cc - a2 * c2s + a3 * c3s
        b = (Float(B0 / A0), Float(B1 / A0), Float(B2 / A0), Float(B3 / A0))
        a = (Float(A1 / A0), Float(A2 / A0), Float(A3 / A0))
    }

    mutating func reset() { z = (0, 0, 0) }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let y = b.0 * x + z.0
        z.0 = b.1 * x - a.0 * y + z.1
        z.1 = b.2 * x - a.1 * y + z.2
        z.2 = b.3 * x - a.2 * y
        return y
    }

    /// Magnitude at a frequency, for tests.
    func magnitude(at freq: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * freq / sampleRate
        func eval(_ c: [Double]) -> (Double, Double) {
            var re = 0.0, im = 0.0
            for (i, v) in c.enumerated() { re += v * cos(-Double(i) * w); im += v * sin(-Double(i) * w) }
            return (re, im)
        }
        let n = eval([Double(b.0), Double(b.1), Double(b.2), Double(b.3)])
        let d = eval([1, Double(a.0), Double(a.1), Double(a.2)])
        return sqrt((n.0 * n.0 + n.1 * n.1) / (d.0 * d.0 + d.1 * d.1))
    }
}
