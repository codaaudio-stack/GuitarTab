import AVFoundation
import AppKit
import CoreAudio
import Foundation
import GuitarKit
import Observation

/// What the analysis thread has heard most recently.
struct ListenSnapshot {
    var note: Int?
    var cents: Double = 0
    var frequency: Double = 0
    var chord: PolyphonicFrame = .silent
    var chordName: String?
}

/// Drains the capture ring on its own high-priority thread and runs the detectors.
final class AnalysisWorker: @unchecked Sendable {
    struct Config: Equatable {
        var sampleRate: Double
        var lowestNote: Int
        var gate: Float
        var a4: Double
        var style: AccidentalStyle
    }

    private let engine: AudioInputEngine
    private let lock = NSLock()
    private var config: Config
    private var configVersion = 0
    private var snapshot = ListenSnapshot()
    private let running = SharedInt(0)
    private var thread: Thread?
    /// Called on the analysis thread for every chord frame (for practice modes).
    var onChordFrame: (@Sendable (PolyphonicFrame, Double) -> Void)?

    init(engine: AudioInputEngine, config: Config) {
        self.engine = engine
        self.config = config
    }

    func start() {
        guard running.load() == 0 else { return }
        running.store(1)
        let thread = Thread { [weak self] in self?.loop() }
        thread.qualityOfService = .userInteractive
        thread.name = "GuitarTab analysis"
        thread.start()
        self.thread = thread
    }

    func stop() {
        running.store(0)
        engine.dataReady.signal()
        thread = nil
    }

    func update(_ newConfig: Config) {
        lock.lock()
        if newConfig != config { config = newConfig; configVersion += 1 }
        lock.unlock()
    }

    func read() -> ListenSnapshot {
        lock.lock(); defer { lock.unlock() }
        return snapshot
    }

    private func loop() {
        var version = -1
        var analyzer: AudioAnalyzer!
        var stabilizer = NoteStabilizer()
        var current: Config!
        var scratch = [Float](repeating: 0, count: 1024)
        // Drop anything captured before we started.
        while scratch.withUnsafeMutableBufferPointer({ engine.ring.read(into: $0.baseAddress!, count: 1024) }) > 0 {}

        while running.load() == 1 {
            _ = engine.dataReady.wait(timeout: .now() + .milliseconds(50))
            lock.lock()
            if version != configVersion {
                version = configVersion
                if current == nil || current.sampleRate != config.sampleRate || current.lowestNote != config.lowestNote {
                    analyzer = AudioAnalyzer(sampleRate: config.sampleRate, lowestNote: config.lowestNote)
                    analyzer.chords.noteRange = (config.lowestNote - 2)...90
                }
                current = config
                analyzer.pitch.minimumLevel = config.gate
                analyzer.chords.minimumLevel = config.gate
                stabilizer = NoteStabilizer(a4: config.a4)
            }
            lock.unlock()

            while true {
                let n = scratch.withUnsafeMutableBufferPointer { engine.ring.read(into: $0.baseAddress!, count: 1024) }
                if n == 0 { break }
                let events = scratch.withUnsafeBufferPointer { analyzer.process(UnsafeBufferPointer(rebasing: $0[0..<n])) }
                for event in events { handle(event, &stabilizer, current) }
            }
        }
    }

    private func handle(_ event: AnalysisEvent, _ stabilizer: inout NoteStabilizer, _ config: Config) {
        switch event {
        case let .pitch(reading, _):
            let note = stabilizer.update(reading)
            lock.lock()
            snapshot.note = note
            snapshot.cents = stabilizer.cents
            snapshot.frequency = stabilizer.frequency
            lock.unlock()
        case let .chord(frame, time):
            onChordFrame?(frame, time)
            let name = frame.notes.count >= 2
                ? ChordRecognizer.identify(frame, style: config.style, limit: 1, lowestNote: config.lowestNote).first?.chord.prettySymbol
                : nil
            lock.lock()
            snapshot.chord = frame
            snapshot.chordName = name
            lock.unlock()
        }
    }
}

/// The app's connection to the guitar: which input is used, its levels, and what it hears.
/// Input runs only while a screen that listens is open, so the mic indicator stays off
/// otherwise.
@MainActor
@Observable
final class AudioMonitor {
    enum Status: Equatable {
        case idle
        case denied
        case running
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var devices: [AudioInputDevice] = []
    private(set) var activeDevice: AudioInputDevice?
    /// True when the chosen device is unplugged and another input stands in for it.
    private(set) var usingFallback = false
    private(set) var format: AudioInputEngine.Format?
    /// Recent peak of each channel of the active device, in dBFS.
    private(set) var channelLevels: [Float] = []
    private(set) var heard = ListenSnapshot()
    private(set) var findingGuitar = false

    var channel: Int {
        guard let device = activeDevice else { return 0 }
        return min(settings.inputChannels[device.uid] ?? 0, max(0, device.channelCount - 1))
    }

    /// The chosen channel's level in dBFS.
    var level: Float { channelLevels.indices.contains(channel) ? channelLevels[channel] : -120 }

    private let settings: AppSettings
    private let engine = AudioInputEngine()
    private var worker: AnalysisWorker?
    private var listeners = 0
    private var deviceObserver: AnyObject?
    private var timer: Timer?
    private var findPeaks: [Float] = []
    private var findStarted: Date?

    init(settings: AppSettings) {
        self.settings = settings
        refreshDevices()
        deviceObserver = AudioDevices.observeChanges { [weak self] in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
    }

    // MARK: Who's listening

    /// Call when a listening screen appears; input starts with the first one.
    func acquire() {
        listeners += 1
        if listeners == 1 { Task { await start() } }
    }

    /// Call when it disappears; input stops after the last one.
    func release() {
        listeners = max(0, listeners - 1)
        if listeners == 0 { stop() }
    }

    // MARK: Choosing the input

    /// Uses this device from now on (empty UID = the system default input).
    func select(deviceUID: String) {
        settings.inputDeviceUID = deviceUID
        restart()
    }

    func select(channel: Int) {
        guard let device = activeDevice else { return }
        settings.inputChannels[device.uid] = channel
        engine.channel.store(channel)
    }

    /// Listens to every channel for a few seconds and picks the one the guitar is on.
    func findGuitar() {
        guard status == .running else { return }
        findingGuitar = true
        findStarted = Date()
        findPeaks = Array(repeating: 0, count: activeDevice?.channelCount ?? 0)
    }

    /// Re-reads tuning, gate and reference pitch.
    func settingsChanged() {
        guard let format else { return }
        worker?.update(config(sampleRate: format.sampleRate))
    }

    // MARK: Engine

    private func start() async {
        guard listeners > 0, status != .running else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard granted else { status = .denied; return }
        default:
            status = .denied
            return
        }
        guard listeners > 0 else { return }
        refreshDevices()
        guard let device = chooseDevice() else {
            status = .failed("No audio input found. Connect an interface or allow the built-in microphone.")
            return
        }
        do {
            engine.channel.store(min(settings.inputChannels[device.uid] ?? 0, device.channelCount - 1))
            let format = try engine.start(device: device.id)
            self.format = format
            activeDevice = device
            channelLevels = Array(repeating: -120, count: format.channels)
            let worker = AnalysisWorker(engine: engine, config: config(sampleRate: format.sampleRate))
            worker.start()
            self.worker = worker
            status = .running
            startTimer()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        worker?.stop()
        worker = nil
        engine.stop()
        format = nil
        findingGuitar = false
        heard = ListenSnapshot()
        if status == .running { status = .idle }
    }

    private func restart() {
        stop()
        if listeners > 0 { Task { await start() } }
    }

    private func config(sampleRate: Double) -> AnalysisWorker.Config {
        AnalysisWorker.Config(sampleRate: sampleRate,
                              lowestNote: settings.tuning.openNotes.min() ?? 40,
                              gate: Float(pow(10, settings.noiseGateDB / 20)),
                              a4: settings.a4Reference,
                              style: settings.accidentalStyle)
    }

    private func chooseDevice() -> AudioInputDevice? {
        let preferred = settings.inputDeviceUID
        if !preferred.isEmpty, let device = devices.first(where: { $0.uid == preferred }) {
            usingFallback = false
            return device
        }
        usingFallback = !preferred.isEmpty
        if let id = AudioDevices.defaultInputDeviceID(), let device = devices.first(where: { $0.id == id }) { return device }
        return devices.first
    }

    private func refreshDevices() {
        devices = AudioDevices.inputDevices()
    }

    private func devicesChanged() {
        refreshDevices()
        guard listeners > 0 else { return }
        let wanted = chooseDevice()
        // Unplugged, or the preferred interface came back: switch over.
        if wanted?.uid != activeDevice?.uid || !devices.contains(where: { $0.uid == activeDevice?.uid }) {
            restart()
        }
    }

    // MARK: UI updates (60 per second)

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let peaks = engine.takePeaks()
        if channelLevels.count != peaks.count { channelLevels = Array(repeating: -120, count: peaks.count) }
        for i in peaks.indices {
            let db = peaks[i] > 0 ? 20 * log10(peaks[i]) : -120
            // Fast attack, slow release, like a hardware meter.
            channelLevels[i] = db > channelLevels[i] ? db : max(db, channelLevels[i] - 1.2)
        }
        if let worker { heard = worker.read() }

        if findingGuitar, let started = findStarted {
            for i in peaks.indices where i < findPeaks.count { findPeaks[i] = max(findPeaks[i], peaks[i]) }
            if Date().timeIntervalSince(started) > 4 {
                findingGuitar = false
                if let best = findPeaks.indices.max(by: { findPeaks[$0] < findPeaks[$1] }), findPeaks[best] > 0.003 {
                    select(channel: best)
                }
            }
        }
    }

    /// Opens the microphone privacy pane in System Settings.
    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
}
