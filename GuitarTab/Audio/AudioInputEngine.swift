import AudioToolbox
import CoreAudio
import Foundation
import GuitarKit

/// Low-latency capture straight from a Core Audio device through an AUHAL unit.
///
/// The real-time callback only copies the chosen channel into a lock-free ring and keeps a
/// peak level for every channel; it never allocates, locks or analyses. A separate
/// high-priority thread drains the ring and runs the detectors.
final class AudioInputEngine: @unchecked Sendable {
    struct Format: Equatable {
        var sampleRate: Double
        var channels: Int
        /// Device I/O buffer, in frames.
        var bufferFrames: Int
        /// Input latency the device reports (converter plus safety offset), in frames.
        var deviceLatencyFrames: Int

        var bufferMilliseconds: Double { Double(bufferFrames) / sampleRate * 1000 }
        var inputMilliseconds: Double { Double(bufferFrames + deviceLatencyFrames) / sampleRate * 1000 }
    }

    enum EngineError: LocalizedError {
        case coreAudio(String, OSStatus)
        var errorDescription: String? {
            switch self {
            case let .coreAudio(step, status): return "Couldn't \(step) (Core Audio error \(status))."
            }
        }
    }

    /// The chosen channel's samples, for the analysis thread.
    let ring = AudioRingBuffer(capacity: 1 << 16)
    /// Selected input channel, 0-based. Read by the audio thread.
    let channel = SharedInt(0)
    /// Peak of each channel since the UI last read it.
    private(set) var peaks = PeakMeters(count: 0)
    /// Raw copy of the chosen channel while a diagnostic recording runs (1 = recording).
    let recording = SharedInt(0)
    let recordRing = AudioRingBuffer(capacity: 1 << 18)
    /// Listen-back: when 1, the callback runs `tone` on the chosen channel and queues the
    /// result for `output`. Detection always gets the clean signal.
    let monitoring = SharedInt(0)
    let output = AudioOutputEngine()
    /// Created for each start at the device's rate; constant while the unit runs.
    private(set) var tone: ToneChain?
    private var toneL: UnsafeMutablePointer<Float>?
    private var toneR: UnsafeMutablePointer<Float>?
    /// Signalled by the audio thread whenever new samples arrive.
    let dataReady = DispatchSemaphore(value: 0)

    private var unit: AudioUnit?
    private var bufferList: UnsafeMutableAudioBufferListPointer?
    private var maxFrames: UInt32 = 4096
    private(set) var format: Format?

    deinit { stop() }

    /// Opens the device and starts capture. Returns the format in use.
    func start(device: AudioDeviceID, preferredBufferFrames: UInt32 = 128) throws -> Format {
        stop()
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                             componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &desc) else { throw EngineError.coreAudio("find the input unit", -1) }
        var newUnit: AudioUnit?
        try check(AudioComponentInstanceNew(component, &newUnit), "create the input unit")
        guard let au = newUnit else { throw EngineError.coreAudio("create the input unit", -1) }
        unit = au

        var on: UInt32 = 1, off: UInt32 = 0
        try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, 4), "enable input")
        try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, 4), "disable output")
        var deviceID = device
        try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)), "select the input device")

        // Ask for a small I/O buffer: 128 frames is about 2.7 ms at 48 kHz.
        let frames = Self.setBufferSize(device, preferred: preferredBufferFrames)

        // The device side of the input bus tells us its rate and channel count.
        var hardware = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioUnitGetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size), "read the input format")
        let channels = max(1, Int(hardware.mChannelsPerFrame))
        let rate = hardware.mSampleRate > 0 ? hardware.mSampleRate : 48000

        // We take every channel as non-interleaved Float32 at the device's own rate.
        var client = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                                 mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, size), "set the capture format")

        size = 4
        _ = AudioUnitGetProperty(au, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, &size)
        maxFrames = max(maxFrames, 4096)

        let list = AudioBufferList.allocate(maximumBuffers: channels)
        for i in 0..<channels {
            list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: maxFrames * 4,
                                  mData: UnsafeMutableRawPointer.allocate(byteCount: Int(maxFrames) * 4, alignment: 16))
        }
        bufferList = list
        tone = ToneChain(sampleRate: rate, maxFrames: Int(maxFrames))
        toneL = .allocate(capacity: Int(maxFrames))
        toneR = .allocate(capacity: Int(maxFrames))
        peaks = PeakMeters(count: channels)
        if channel.load() >= channels { channel.store(0) }

        var callback = AURenderCallbackStruct(inputProc: inputCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
                                       &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "install the input callback")
        try check(AudioUnitInitialize(au), "start the input unit")
        try check(AudioOutputUnitStart(au), "start recording")

        let latency = Self.deviceLatency(device)
        let result = Format(sampleRate: rate, channels: channels, bufferFrames: Int(frames), deviceLatencyFrames: latency)
        format = result
        return result
    }

    func stop() {
        if let au = unit {
            _ = AudioOutputUnitStop(au)
            _ = AudioUnitUninitialize(au)
            _ = AudioComponentInstanceDispose(au)
        }
        unit = nil
        if let list = bufferList {
            for buffer in list { buffer.mData?.deallocate() }
            free(list.unsafeMutablePointer)
        }
        bufferList = nil
        toneL?.deallocate(); toneR?.deallocate()
        toneL = nil; toneR = nil
        tone = nil
        format = nil
    }

    /// Takes the samples recorded since the last call.
    func drainRecording() -> [Float] {
        let n = recordRing.available
        guard n > 0 else { return [] }
        var out = [Float](repeating: 0, count: n)
        let got = out.withUnsafeMutableBufferPointer { recordRing.read(into: $0.baseAddress!, count: n) }
        return Array(out[0..<got])
    }

    /// Reads and clears each channel's peak (linear, 0…1+).
    func takePeaks() -> [Float] { peaks.take() }

    // MARK: Real-time path

    fileprivate func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                            _ time: UnsafePointer<AudioTimeStamp>, _ frames: UInt32) -> OSStatus {
        guard let au = unit, let list = bufferList, frames <= maxFrames else { return noErr }
        for i in 0..<list.count { list[i].mDataByteSize = frames * 4 }
        let status = AudioUnitRender(au, flags, time, 1, frames, list.unsafeMutablePointer)
        guard status == noErr else { return status }
        let n = Int(frames)
        for i in 0..<list.count {
            guard let data = list[i].mData?.assumingMemoryBound(to: Float.self) else { continue }
            var peak: Float = 0
            for j in 0..<n { peak = max(peak, abs(data[j])) }
            peaks.update(i, peak: peak)
        }
        let selected = channel.load()
        if selected < list.count, let data = list[selected].mData?.assumingMemoryBound(to: Float.self) {
            ring.write(data, count: n)
            if recording.load() == 1 { _ = recordRing.write(data, count: n) }
            if monitoring.load() == 1, let tone, let l = toneL, let r = toneR {
                tone.process(data, left: l, right: r, frames: n)
                _ = output.left.write(l, count: n)
                _ = output.right.write(r, count: n)
            }
            dataReady.signal()
        }
        return noErr
    }

    // MARK: Helpers

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw EngineError.coreAudio(step, status) }
    }

    static func setBufferSize(_ device: AudioDeviceID, preferred: UInt32) -> UInt32 {
        var rangeAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSizeRange,
                                                      mScope: kAudioObjectPropertyScopeGlobal,
                                                      mElement: kAudioObjectPropertyElementMain)
        var range = AudioValueRange()
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        var frames = preferred
        if AudioObjectGetPropertyData(device, &rangeAddress, 0, nil, &size, &range) == noErr {
            frames = UInt32(min(max(Double(preferred), range.mMinimum), range.mMaximum))
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectSetPropertyData(device, &address, 0, nil, 4, &frames)
        var actual = frames
        size = 4
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &actual)
        return actual
    }

    static func deviceLatency(_ device: AudioDeviceID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeInput) -> Int {
        var total = 0
        for selector in [kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                     mElement: kAudioObjectPropertyElementMain)
            var value = UInt32(0)
            var size = UInt32(4)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr { total += Int(value) }
        }
        return total
    }
}

private func inputCallback(_ refCon: UnsafeMutableRawPointer,
                           _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                           _ time: UnsafePointer<AudioTimeStamp>,
                           _ bus: UInt32,
                           _ frames: UInt32,
                           _ data: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    Unmanaged<AudioInputEngine>.fromOpaque(refCon).takeUnretainedValue().render(flags, time, frames)
}
