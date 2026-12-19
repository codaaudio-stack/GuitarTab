import Atomics

/// A lock-free single-producer, single-consumer ring of samples. The audio thread writes
/// and the analysis thread reads; neither ever blocks or allocates.
public final class AudioRingBuffer: @unchecked Sendable {
    public let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<Float>
    private let writeIndex = ManagedAtomic<Int>(0)
    private let readIndex = ManagedAtomic<Int>(0)
    /// Samples dropped because the reader fell behind.
    public let overruns = ManagedAtomic<Int>(0)

    public init(capacity: Int) {
        self.capacity = capacity.nextPowerOfTwo
        mask = self.capacity - 1
        storage = .allocate(capacity: self.capacity)
        storage.initialize(repeating: 0, count: self.capacity)
    }

    deinit { storage.deallocate() }

    /// Producer side. Real-time safe. Returns false (and drops the block) if the ring is full.
    @discardableResult
    public func write(_ samples: UnsafePointer<Float>, count: Int) -> Bool {
        let w = writeIndex.load(ordering: .relaxed)
        let r = readIndex.load(ordering: .acquiring)
        guard capacity - (w - r) >= count else {
            overruns.wrappingIncrement(by: count, ordering: .relaxed)
            return false
        }
        for i in 0..<count { storage[(w + i) & mask] = samples[i] }
        writeIndex.store(w + count, ordering: .releasing)
        return true
    }

    /// Samples ready to read.
    public var available: Int {
        writeIndex.load(ordering: .acquiring) - readIndex.load(ordering: .relaxed)
    }

    /// Consumer side. Reads up to `count` samples and returns how many were read.
    public func read(into destination: UnsafeMutablePointer<Float>, count: Int) -> Int {
        let r = readIndex.load(ordering: .relaxed)
        let w = writeIndex.load(ordering: .acquiring)
        let n = min(count, w - r)
        for i in 0..<n { destination[i] = storage[(r + i) & mask] }
        readIndex.store(r + n, ordering: .releasing)
        return n
    }
}
