import CoreAudio
import Foundation

/// An audio input the Mac can record from: a built-in mic, an audio interface such as a
/// UA Apollo, or a USB guitar cable.
struct AudioInputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    /// Stable across launches and reconnections, unlike `id`.
    let uid: String
    let name: String
    /// One name per input channel, as the driver reports it (for example "Hi-Z 1").
    let channelNames: [String]
    let sampleRate: Double
    let isBuiltIn: Bool

    var channelCount: Int { channelNames.count }

    var kind: String {
        if isBuiltIn { return "Built-in microphone" }
        if channelCount == 1 { return "USB guitar cable or single-input device" }
        return "Audio interface · \(channelCount) inputs"
    }
}

/// Somewhere the listen-back sound can go: built-in speakers, headphones, or an interface's
/// outputs (for example the Apollo's monitor or line outs).
struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let channelNames: [String]
    let sampleRate: Double
    let isBuiltIn: Bool

    var channelCount: Int { channelNames.count }

    /// Stereo pairs ("1–2", "3–4", …) plus each channel alone, as (first channel, stereo).
    var routes: [(first: Int, stereo: Bool, label: String)] {
        var r: [(Int, Bool, String)] = []
        var i = 0
        while i + 1 < channelCount {
            r.append((i, true, "\(channelNames[i]) + \(channelNames[i + 1])"))
            i += 2
        }
        for c in 0..<channelCount { r.append((c, false, channelNames[c] + " (mono)")) }
        return r
    }
}

/// Reads Core Audio's device list.
enum AudioDevices {
    static func inputDevices() -> [AudioInputDevice] {
        allDeviceIDs().compactMap(device(for:)).sorted { a, b in
            if a.isBuiltIn != b.isBuiltIn { return !a.isBuiltIn } // interfaces first
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    static func outputDevices() -> [AudioOutputDevice] {
        allDeviceIDs().compactMap(outputDevice(for:)).sorted { a, b in
            if a.isBuiltIn != b.isBuiltIn { return !a.isBuiltIn }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    static func defaultOutputDeviceID() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    static func outputDevice(for id: AudioDeviceID) -> AudioOutputDevice? {
        let channels = channelCount(id, scope: kAudioObjectPropertyScopeOutput)
        guard channels > 0, let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        if uid.hasPrefix("CADefaultDeviceAggregate") { return nil }
        let name = string(id, kAudioObjectPropertyName) ?? "Audio output"
        let names = (1...channels).map { channel -> String in
            if let n = string(id, kAudioObjectPropertyElementName, scope: kAudioObjectPropertyScopeOutput,
                              element: AudioObjectPropertyElement(channel)), !n.isEmpty {
                return n
            }
            return "Out \(channel)"
        }
        var transport = UInt32(0)
        _ = get(id, kAudioDevicePropertyTransportType, &transport)
        var rate = Float64(0)
        _ = get(id, kAudioDevicePropertyNominalSampleRate, &rate)
        return AudioOutputDevice(id: id, uid: uid, name: name, channelNames: names, sampleRate: rate,
                                 isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn)
    }

    /// Asks a device to run at `rate`. Returns the rate it ends up at.
    @discardableResult
    static func setSampleRate(_ id: AudioDeviceID, _ rate: Double) -> Double {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var current = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &current)
        if current != rate {
            var wanted = Float64(rate)
            _ = AudioObjectSetPropertyData(id, &address, 0, nil, size, &wanted)
            // The change is asynchronous; give the driver a moment.
            for _ in 0..<20 {
                usleep(10_000)
                _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &current)
                if current == rate { break }
            }
        }
        return current
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    static func device(for id: AudioDeviceID) -> AudioInputDevice? {
        let channels = channelCount(id, scope: kAudioObjectPropertyScopeInput)
        guard channels > 0, let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        // Skip aggregate helpers the system creates for itself.
        if uid.hasPrefix("CADefaultDeviceAggregate") { return nil }
        let name = string(id, kAudioObjectPropertyName) ?? "Audio input"
        let names = (1...channels).map { channel -> String in
            if let n = string(id, kAudioObjectPropertyElementName, scope: kAudioObjectPropertyScopeInput,
                              element: AudioObjectPropertyElement(channel)), !n.isEmpty {
                return n
            }
            return "Input \(channel)"
        }
        var transport = UInt32(0)
        _ = get(id, kAudioDevicePropertyTransportType, &transport)
        var rate = Float64(0)
        _ = get(id, kAudioDevicePropertyNominalSampleRate, &rate)
        return AudioInputDevice(id: id, uid: uid, name: name, channelNames: names, sampleRate: rate,
                                isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn)
    }

    /// Calls `handler` on the main queue whenever devices are added or removed, or the
    /// default input changes. Keep the returned token alive.
    static func observeChanges(_ handler: @escaping () -> Void) -> AnyObject {
        let token = ListenerToken(handler: handler)
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            _ = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, token.block)
            token.addresses.append(address)
        }
        return token
    }

    private final class ListenerToken {
        let block: AudioObjectPropertyListenerBlock
        var addresses: [AudioObjectPropertyAddress] = []
        init(handler: @escaping () -> Void) { block = { _, _ in handler() } }
        deinit {
            for var address in addresses {
                _ = AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
            }
        }
    }

    // MARK: Property helpers

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func channelCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                               element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectHasProperty(id, &address),
              AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    @discardableResult
    private static func get<T: BinaryInteger & BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutableBytes(of: &value) { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!) } == noErr
    }

    @discardableResult
    private static func get(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout Float64) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr
    }
}
