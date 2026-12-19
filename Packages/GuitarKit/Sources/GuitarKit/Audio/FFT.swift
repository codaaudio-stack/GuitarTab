import Foundation

/// A radix-2 complex FFT with precomputed tables. Pure Swift, so the same code runs on
/// macOS, iOS and in Linux tests. Not thread-safe: give each analyzer its own instance.
public final class FFT {
    public let size: Int
    private let cosTable: [Float]
    private let sinTable: [Float]
    private let bitReverse: [Int]

    public init(size: Int) {
        precondition(size >= 2 && size & (size - 1) == 0, "FFT size must be a power of two")
        self.size = size
        cosTable = (0..<size / 2).map { Float(cos(2 * Double.pi * Double($0) / Double(size))) }
        sinTable = (0..<size / 2).map { Float(sin(2 * Double.pi * Double($0) / Double(size))) }
        let bits = size.trailingZeroBitCount
        bitReverse = (0..<size).map { i in
            var r = 0, v = i
            for _ in 0..<bits { r = (r << 1) | (v & 1); v >>= 1 }
            return r
        }
    }

    /// In-place forward transform (e^{-iωt}).
    public func forward(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) {
        transform(re, im, sign: -1)
    }

    /// In-place inverse transform, without the 1/N scale.
    public func inverse(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) {
        transform(re, im, sign: 1)
    }

    private func transform(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>, sign: Float) {
        let n = size
        bitReverse.withUnsafeBufferPointer { rev in
            for i in 0..<n {
                let j = rev[i]
                if j > i {
                    swap(&re[i], &re[j])
                    swap(&im[i], &im[j])
                }
            }
        }
        cosTable.withUnsafeBufferPointer { cosT in
            sinTable.withUnsafeBufferPointer { sinT in
                var len = 2
                while len <= n {
                    let half = len >> 1
                    let step = n / len
                    var start = 0
                    while start < n {
                        var k = 0
                        for j in 0..<half {
                            let wr = cosT[k]
                            let wi = sign * sinT[k]
                            let a = start + j
                            let b = a + half
                            let tr = re[b] * wr - im[b] * wi
                            let ti = re[b] * wi + im[b] * wr
                            re[b] = re[a] - tr
                            im[b] = im[a] - ti
                            re[a] += tr
                            im[a] += ti
                            k += step
                        }
                        start += len
                    }
                    len <<= 1
                }
            }
        }
    }
}

extension Int {
    /// The smallest power of two that is at least this value.
    var nextPowerOfTwo: Int {
        var v = 1
        while v < self { v <<= 1 }
        return v
    }
}
