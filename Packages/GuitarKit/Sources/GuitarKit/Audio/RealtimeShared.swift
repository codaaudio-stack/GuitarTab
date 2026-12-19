import Atomics

/// An integer shared between the audio thread and the rest of the app without locks.
public final class SharedInt: @unchecked Sendable {
    private let value: ManagedAtomic<Int>
    public init(_ initial: Int) { value = ManagedAtomic(initial) }
    public func load() -> Int { value.load(ordering: .relaxed) }
    public func store(_ v: Int) { value.store(v, ordering: .relaxed) }
}

/// Per-channel peak meters written by the audio thread and read (and cleared) by the UI.
public final class PeakMeters: @unchecked Sendable {
    private let peaks: [ManagedAtomic<UInt32>]
    public var count: Int { peaks.count }

    public init(count: Int) { peaks = (0..<count).map { _ in ManagedAtomic<UInt32>(0) } }

    /// Real-time safe.
    @inline(__always)
    public func update(_ channel: Int, peak: Float) {
        let old = Float(bitPattern: peaks[channel].load(ordering: .relaxed))
        if peak > old { peaks[channel].store(peak.bitPattern, ordering: .relaxed) }
    }

    /// The highest peak of each channel since the last call (linear), then resets them.
    public func take() -> [Float] {
        peaks.map { Float(bitPattern: $0.exchange(0, ordering: .relaxed)) }
    }
}
