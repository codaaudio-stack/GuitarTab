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

/// Reads Core Audio's device list.
enum AudioDevices {
    static func inputDevices() -> [AudioInputDevice] {
        allDeviceIDs().compactMap(device(for:)).sorted { a, b in
            if a.isBuiltIn != b.isBuiltIn { return !a.isBuiltIn } // interfaces first
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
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
        let channels = inputChannelCount(id)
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
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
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

    private static func inputChannelCount(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioObjectPropertyScopeInput,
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
