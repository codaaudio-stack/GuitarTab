import AVFoundation
import CoreAudio
import GuitarKit
import Observation

/// Plays the metronome on the same output as listen-back. The beat is counted in the audio
/// itself (`MetronomeVoice`), so it stays steady whatever the screen is doing.
@MainActor
@Observable
final class Metronome {
    private(set) var running = false
    /// Why it couldn't start, if it couldn't.
    private(set) var problem: String?
    @ObservationIgnored private(set) var voice = MetronomeVoice(sampleRate: 48000)
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var observer: NSObjectProtocol?

    func start(device: AudioDeviceID?, route: (first: Int, stereo: Bool)) {
        stop()
        let engine = AVAudioEngine()
        engine.selectOutput(device)
        voice = MetronomeVoice(sampleRate: engine.outputRate, settingsOf: voice)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: voice.sampleRate, channels: 1) else { return }
        let source = AVAudioSourceNode(format: format) { [voice] _, _, frames, list in
            for buffer in UnsafeMutableAudioBufferListPointer(list) {
                guard let out = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                voice.render(into: out, count: Int(frames))
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mapOutput(route)
        do {
            try engine.start()
        } catch {
            problem = error.localizedDescription
            return
        }
        self.engine = engine
        running = true
        // The engine stops itself when the output changes its sample rate or channels
        // (listen-back starting can do that): pick the beat up again.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let current = self.engine, !current.isRunning else { return }
                self.start(device: device, route: route)
            }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine = nil
        running = false
        problem = nil
    }
}

extension AVAudioEngine {
    /// Plays on this device (nil: the system's output). Call before connecting anything.
    func selectOutput(_ device: AudioDeviceID?) {
        guard var id = device, let unit = outputNode.audioUnit else { return }
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                             &id, UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    /// The device's own rate. Sound made at any other is converted, and with small buffers the
    /// conversion runs fast (0.5% at 44.1 kHz): enough to pull a beat off and a note sharp.
    var outputRate: Double {
        let rate = outputNode.outputFormat(forBus: 0).sampleRate
        return rate > 0 ? rate : 48000
    }

    /// Sends the sound to the chosen channels, when they aren't the first pair.
    func mapOutput(_ route: (first: Int, stereo: Bool)) {
        let channels = Int(outputNode.outputFormat(forBus: 0).channelCount)
        guard route.first > 0, route.first < channels else { return }
        var map = [NSNumber](repeating: -1, count: channels)
        map[route.first] = 0
        if route.stereo, route.first + 1 < channels { map[route.first + 1] = 1 }
        outputNode.auAudioUnit.channelMap = map
    }
}
