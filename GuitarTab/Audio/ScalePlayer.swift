import AVFoundation
import CoreAudio
import GuitarKit

/// Plays a run of notes as sound, on the same output as listen-back.
@MainActor
final class ScalePlayer {
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?

    /// Renders and starts the run. Returns once it is sounding.
    func play(_ midiNotes: [Int], spacing: Double, a4: Double, device: AudioDeviceID?, route: (first: Int, stereo: Bool)) async throws {
        stop()
        let rate = 48000.0
        let samples = await Task.detached(priority: .userInitiated) {
            var synth = GuitarSynth(sampleRate: rate)
            synth.a4 = a4
            // Each note is damped as the next one starts, like a finger lifting.
            let length = spacing + 0.08
            var mix = [Float](repeating: 0, count: Int((spacing * Double(midiNotes.count) + 1.2) * rate))
            for (i, midi) in midiNotes.enumerated() {
                let last = i == midiNotes.count - 1
                let one = synth.render([.init(midi: Double(midi), start: 0)], duration: last ? 1.2 : length)
                let start = Int(Double(i) * spacing * rate)
                let fade = Int(0.08 * rate)
                for j in one.indices where start + j < mix.count {
                    mix[start + j] += one[j] * min(1, Float(one.count - j) / Float(fade))
                }
            }
            let peak = mix.reduce(Float(0.001)) { max($0, abs($1)) }
            return mix.map { $0 / peak * 0.5 }
        }.value
        try Task.checkCancellation()

        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        if var id = device, let unit = engine.outputNode.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for i in samples.indices { data[0][i] = samples[i] }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        let channels = Int(engine.outputNode.outputFormat(forBus: 0).channelCount)
        if route.first > 0, route.first < channels {
            var map = [NSNumber](repeating: -1, count: channels)
            map[route.first] = 0
            if route.stereo, route.first + 1 < channels { map[route.first + 1] = 1 }
            engine.outputNode.auAudioUnit.channelMap = map
        }
        try engine.start()
        node.play()
        node.scheduleBuffer(buffer, completionHandler: nil)
        self.engine = engine
        self.node = node
    }

    func stop() {
        node?.stop()
        engine?.stop()
        node = nil
        engine = nil
    }
}
