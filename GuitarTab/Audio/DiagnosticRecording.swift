import Foundation

/// Saves a raw input recording with the detector readings, so recognition problems with a
/// real guitar and interface can be reproduced and fixed offline.
enum DiagnosticRecording {
    static func save(samples: [Float], sampleRate: Double, log: [String], info: String) throws -> URL {
        let fm = FileManager.default
        let downloads = try fm.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = downloads.appendingPathComponent("GuitarTab diagnostic \(stamp)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try wav(samples, sampleRate: sampleRate).write(to: folder.appendingPathComponent("input.wav"))
        try (log.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("readings.csv"), atomically: true, encoding: .utf8)
        var peak: Float = 0, sum: Double = 0
        for s in samples { peak = max(peak, abs(s)); sum += Double(s * s) }
        let rms = (sum / Double(max(samples.count, 1))).squareRoot()
        let summary = info + "\nsamples: \(samples.count)\npeak dBFS: \(20 * log10(Double(max(peak, 1e-9))))\nrms dBFS: \(20 * log10(max(rms, 1e-9)))\n"
        try summary.write(to: folder.appendingPathComponent("info.txt"), atomically: true, encoding: .utf8)
        return folder
    }

    /// Mono 32-bit float WAV.
    static func wav(_ samples: [Float], sampleRate: Double) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 4)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(3); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 4); u16(4); u16(32)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}
