import AudioToolbox
import CoreAudio
import Foundation
import GuitarKit

/// Plays the processed listen-back sound on a chosen device and channel pair.
///
/// The input callback runs the tone chain and writes left and right into two lock-free
/// rings; this unit's render callback reads them into the chosen output channels and keeps
/// the ring short, so the added delay stays at about one buffer.
final class AudioOutputEngine: @unchecked Sendable {
    struct Format: Equatable {
        var sampleRate: Double
        var channels: Int
        var bufferFrames: Int
        var deviceLatencyFrames: Int
    }

    let left = AudioRingBuffer(capacity: 1 << 14)
    let right = AudioRingBuffer(capacity: 1 << 14)
    /// First output channel (0-based) and whether to use the next one as the right side.
    let firstChannel = SharedInt(0)
    let stereo = SharedInt(1)
    /// Frames to keep queued before playing, set from the buffer sizes.
    let target = SharedInt(256)

    private var unit: AudioUnit?
    private(set) var format: Format?
    private var scratchL: UnsafeMutablePointer<Float>
    private var scratchR: UnsafeMutablePointer<Float>
    private let scratchSize = 8192
    private var primed = false

    init() {
        scratchL = .allocate(capacity: scratchSize)
        scratchR = .allocate(capacity: scratchSize)
    }

    deinit {
        stop()
        scratchL.deallocate(); scratchR.deallocate()
    }

    func start(device: AudioDeviceID, sampleRate: Double, preferredBufferFrames: UInt32 = 128) throws -> Format {
        stop()
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                             componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &desc) else { throw AudioInputEngine.EngineError.coreAudio("find the output unit", -1) }
        var newUnit: AudioUnit?
        try check(AudioComponentInstanceNew(component, &newUnit), "create the output unit")
        guard let au = newUnit else { throw AudioInputEngine.EngineError.coreAudio("create the output unit", -1) }
        unit = au

        var deviceID = device
        try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)), "select the output device")
        let frames = AudioInputEngine.setBufferSize(device, preferred: preferredBufferFrames)

        var hardware = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioUnitGetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &hardware, &size), "read the output format")
        let channels = max(1, Int(hardware.mChannelsPerFrame))
        // We render at the input's rate; the unit converts if the device runs at another.
        var client = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                                 mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &client, size), "set the playback format")

        var callback = AURenderCallbackStruct(inputProc: outputCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                       &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "install the playback callback")
        primed = false
        try check(AudioUnitInitialize(au), "start the output unit")
        try check(AudioOutputUnitStart(au), "start playback")
        let latency = AudioInputEngine.deviceLatency(device, scope: kAudioObjectPropertyScopeOutput)
        let result = Format(sampleRate: hardware.mSampleRate, channels: channels, bufferFrames: Int(frames), deviceLatencyFrames: latency)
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
        format = nil
    }

    // MARK: Real-time path

    fileprivate func render(_ frames: UInt32, _ data: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
        guard let data else { return noErr }
        let list = UnsafeMutableAudioBufferListPointer(data)
        let n = min(Int(frames), scratchSize)
        for buffer in list { if let p = buffer.mData { memset(p, 0, Int(buffer.mDataByteSize)) } }

        // Wait until a little audio is queued, then play; if the queue grows (clock drift),
        // drop the excess so the delay can't creep up.
        let available = left.available
        let want = target.load()
        if !primed {
            guard available >= want else { return noErr }
            primed = true
        }
        if available > want + n * 3 {
            var drop = available - want
            while drop > 0 {
                let k = min(drop, scratchSize)
                _ = left.read(into: scratchL, count: k)
                _ = right.read(into: scratchR, count: k)
                drop -= k
            }
        }
        let gotL = left.read(into: scratchL, count: n)
        _ = right.read(into: scratchR, count: gotL)
        if gotL < n { primed = false }   // underrun: refill before playing again

        let first = firstChannel.load()
        let useStereo = stereo.load() == 1
        if first < list.count, let l = list[first].mData?.assumingMemoryBound(to: Float.self) {
            if useStereo, first + 1 < list.count, let r = list[first + 1].mData?.assumingMemoryBound(to: Float.self) {
                for i in 0..<gotL { l[i] = scratchL[i]; r[i] = scratchR[i] }
            } else {
                for i in 0..<gotL { l[i] = 0.5 * (scratchL[i] + scratchR[i]) }
            }
        }
        return noErr
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw AudioInputEngine.EngineError.coreAudio(step, status) }
    }
}

private func outputCallback(_ refCon: UnsafeMutableRawPointer,
                            _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                            _ time: UnsafePointer<AudioTimeStamp>,
                            _ bus: UInt32,
                            _ frames: UInt32,
                            _ data: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    Unmanaged<AudioOutputEngine>.fromOpaque(refCon).takeUnretainedValue().render(frames, data)
}
