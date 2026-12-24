import AVFoundation
import AppKit
import CoreAudio
import Foundation
import GuitarKit
import Observation

/// What the analysis thread has heard most recently.
struct ListenSnapshot: Equatable {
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
    /// Detector readings collected during a diagnostic recording (nil when not logging).
    private var recordLog: [String]?
    /// Samples skipped because analysis fell behind real time.
    let skippedSamples = SharedInt(0)
    /// Called on the analysis thread for every chord frame (for practice modes).
    var onChordFrame: (@Sendable (PolyphonicFrame, Double) -> Void)?
    /// Called on the analysis thread for every single-note reading: the steady note, its level
    /// and the stream time.
    var onNote: (@Sendable (Int?, Float, Double) -> Void)?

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

    /// Starts or stops collecting detector readings; stopping returns them.
    func startLog() {
        lock.lock(); recordLog = ["time_s,kind,detail"]; lock.unlock()
    }

    /// Adds a line from the app (what a page heard and did) to the log being recorded, at the
    /// latest analysis time, so it lines up with the readings.
    func appendLog(_ kind: String, _ detail: String) {
        lock.lock(); defer { lock.unlock() }
        guard recordLog != nil else { return }
        let clean = detail.replacingOccurrences(of: "\n", with: " ")
        recordLog?.append(String(format: "%.4f,", latestTime) + kind + "," + clean)
    }
    private var latestTime: Double = 0

    func stopLog() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let log = recordLog ?? []
        recordLog = nil
        return log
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

            // If analysis ever falls behind (a busy machine), jump to the newest audio instead
            // of working through stale sound: a tuner must show what is playing now.
            let backlog = engine.ring.available
            let limit = Int(current.sampleRate * 0.15)
            if backlog > limit {
                var drop = backlog - limit / 2
                while drop > 0 {
                    let n = scratch.withUnsafeMutableBufferPointer { engine.ring.read(into: $0.baseAddress!, count: min(1024, drop)) }
                    if n == 0 { break }
                    drop -= n
                    skippedSamples.store(skippedSamples.load() + n)
                }
                analyzer.reset()
            }
            while true {
                let n = scratch.withUnsafeMutableBufferPointer { engine.ring.read(into: $0.baseAddress!, count: 1024) }
                if n == 0 { break }
                let events = scratch.withUnsafeBufferPointer { analyzer.process(UnsafeBufferPointer(rebasing: $0[0..<n])) }
                for event in events { handle(event, &stabilizer, current) }
            }
        }
    }

    /// Names the chord on the tuner: only a strum (three of its tones or more struck together,
    /// or a power chord's root and 5th), never one note with its harmonics or a melody
    /// ringing on. The name shows while the strum sounds.
    private let namer = ChordFollower(enabled: true)

    private func handle(_ event: AnalysisEvent, _ stabilizer: inout NoteStabilizer, _ config: Config) {
        switch event {
        case let .pitch(reading, time):
            let note = stabilizer.update(reading)
            onNote?(note, reading?.level ?? 0, time)
            lock.lock()
            if recordLog != nil {
                let r = reading.map { String(format: "%.2f Hz clarity %.3f level %.5f", $0.frequency, $0.clarity, $0.level) } ?? "none"
                recordLog?.append(String(format: "%.4f,pitch,", time) + r + (note.map { " -> note \($0) \(String(format: "%+.1f", stabilizer.cents))c" } ?? ""))
            }
            snapshot.note = note
            snapshot.cents = stabilizer.cents
            snapshot.frequency = stabilizer.frequency
            lock.unlock()
        case let .chord(frame, time):
            lock.lock(); latestTime = time; lock.unlock()
            onChordFrame?(frame, time)
            namer.style = config.style
            namer.lowestNote = config.lowestNote
            namer.process(frame, time: time)
            let named = namer.read()
            let name = !frame.notes.isEmpty && named.strum ? named.chord?.prettySymbol : nil
            lock.lock()
            if recordLog != nil {
                let notes = frame.notes.map { "\($0.midi):\(String(format: "%.2f", $0.strength))" }.joined(separator: " ")
                recordLog?.append(String(format: "%.4f,chord,level %.5f ", time, frame.level) + notes + " " + (name ?? ""))
            }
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
    // MARK: Listen-back state
    private(set) var outputDevices: [AudioOutputDevice] = []
    private(set) var activeOutput: AudioOutputDevice?
    /// The player switched listen-back on (input keeps running while it is).
    private(set) var monitoringOn = false
    /// Why listen-back couldn't start, if it couldn't.
    private(set) var monitorMessage: String?
    private(set) var outputFormat: AudioOutputEngine.Format?
    @ObservationIgnored private var currentTone = TonePreset.studioClean

    /// 0…1 while a diagnostic recording runs.
    private(set) var recordingProgress: Double?
    /// Where the last diagnostic recording was saved, or why it failed.
    private(set) var lastRecording: Result<URL, Error>?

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
    @ObservationIgnored private var timer: Task<Void, Never>?
    private var findPeaks: [Float] = []
    private var findStarted: Date?

    init(settings: AppSettings) {
        self.settings = settings
        refreshDevices()
        deviceObserver = AudioDevices.observeChanges { [weak self] in
            Task { @MainActor in self?.devicesChanged() }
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

    /// Records the raw input plus the detector readings to Downloads, until `stopRecording()`
    /// or a 10-minute safety cap.
    func recordDiagnostic() {
        guard status == .running, let worker, let format, let device = activeDevice else { return }
        let info = """
        device: \(device.name) (\(device.uid))
        kind: \(device.kind)
        channel: \(channel) of \(format.channels) (\(device.channelNames.indices.contains(channel) ? device.channelNames[channel] : "unnamed"))
        sample rate: \(format.sampleRate)
        buffer frames: \(format.bufferFrames), device latency frames: \(format.deviceLatencyFrames)
        gate dB: \(settings.noiseGateDB)
        a4: \(settings.a4Reference)
        tuning: \(settings.tuning.name) \(settings.tuning.openNotes)
        """
        lastRecording = nil
        recordingProgress = 0
        recordInfo = info
        recordSamples = []
        recordSamples.reserveCapacity(Int(format.sampleRate * (Self.recordSeconds + 1)))
        recordTarget = Int(format.sampleRate * Self.recordSeconds)
        recordStarted = Date()
        recordingElapsed = 0
        stopRequested = false
        _ = engine.drainRecording()
        worker.startLog()
        engine.recording.store(1)
    }

    /// Up to 10 minutes: long enough for 50 chords in Improvise.
    private static let recordSeconds = 600.0
    @ObservationIgnored private var recordSamples: [Float] = []
    @ObservationIgnored private var stopRequested = false
    /// Seconds recorded so far.
    private(set) var recordingElapsed: TimeInterval = 0

    /// While a test is recording: adds what a page heard and did to its log (Improvise's history).
    func logEvent(_ kind: String, _ detail: String) {
        guard recordStarted != nil else { return }
        worker?.appendLog(kind, detail)
    }
    var isRecording: Bool { recordingProgress != nil && recordStarted != nil }

    /// Ends the diagnostic recording and saves it.
    func stopRecording() {
        guard recordStarted != nil else { return }
        stopRequested = true
        pumpRecording()
    }
    @ObservationIgnored private var recordTarget = 0
    private var recordStarted: Date?
    @ObservationIgnored private var recordInfo = ""

    /// Collects recorded audio; stops at the target length, or after a timeout whatever happens.
    private func pumpRecording() {
        guard let started = recordStarted else { return }
        recordSamples.append(contentsOf: engine.drainRecording())
        recordingProgress = min(Double(recordSamples.count) / Double(max(recordTarget, 1)), 1)
        recordingElapsed = Date().timeIntervalSince(started)
        let timedOut = recordingElapsed > Self.recordSeconds + 5
        guard recordSamples.count >= recordTarget || timedOut || stopRequested || status != .running else { return }
        stopRequested = false
        engine.recording.store(0)
        recordStarted = nil
        let log = worker?.stopLog() ?? []
        let skipped = worker?.skippedSamples.load() ?? 0
        let overruns = engine.ring.overruns.load(ordering: .relaxed)
        let info = recordInfo + "\nanalysis skipped samples: \(skipped)\ncapture ring overruns: \(overruns)\ntimed out: \(timedOut)\n"
        let samples = recordSamples, rate = format?.sampleRate ?? 48000
        recordSamples = []
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                Result { try DiagnosticRecording.save(samples: samples, sampleRate: rate, log: log, info: info) }
            }.value
            self?.lastRecording = result
            self?.recordingProgress = nil
        }
    }

    // MARK: Chord target (Learn mode)

    /// Checks live playing against the chord on screen, on the analysis thread.
    @ObservationIgnored let chordTarget = ChordTargetTracker()
    private(set) var targetState = ChordTargetTracker.State()

    /// Starts checking for a chord (nil stops).
    /// Returns the tracker's generation for this target, to match against `targetState.generation`.
    @discardableResult
    func setChordTarget(_ chord: Chord?) -> Int {
        let generation = chordTarget.setTarget(chord, lowestNote: settings.tuning.openNotes.min() ?? 40)
        targetState = chordTarget.read()
        return generation
    }

    /// Stops checking, but only if the target is still the one this caller set. Another page
    /// may already have set its own (SwiftUI shows the new page before the old one goes).
    func clearChordTarget(ifGeneration generation: Int) {
        guard chordTarget.read().generation == generation else { return }
        setChordTarget(nil)
    }

    /// Tells the checker which shape is shown (nil: any shape), so it can listen string by string.
    func setChordShape(_ voicing: Voicing?) {
        let open = settings.tuning.openNotes
        let notes = voicing?.frets.enumerated().compactMap { i, fret -> Int? in
            guard let fret, open.indices.contains(i) else { return nil }
            return open[i] + fret
        } ?? []
        chordTarget.setShape(notes)
    }

    // MARK: Chord follower (Improvise mode)

    /// Names each chord the player strums, on the analysis thread.
    @ObservationIgnored let chordFollower = ChordFollower(enabled: false)
    private(set) var followState = ChordFollower.State()

    /// Starts or stops naming strummed chords. Keeps the sequence counting, so a page that
    /// comes back doesn't mistake an old chord for a new one.
    func followChords(_ on: Bool) {
        chordFollower.setEnabled(on, lowestNote: settings.tuning.openNotes.min() ?? 40)
        followState = chordFollower.read()
    }

    // MARK: Scale notes (Scale mode)

    /// Checks single notes against the scale range on screen, on the analysis thread.
    @ObservationIgnored let scaleTracker = ScaleTracker()
    private(set) var scaleState = ScaleTracker.State()

    /// Testing aid: with `--demo-scale` the Scales page plays itself, so the live input is ignored.
    static let demoScale = CommandLine.arguments.contains("--demo-scale")

    /// Starts checking for these pitches in any order (empty stops). Returns the generation.
    @discardableResult
    func setScaleTarget(pitches: Set<Int>, scale: Set<PitchClass>) -> Int {
        let generation = scaleTracker.setTarget(pitches: pitches, scale: scale)
        scaleState = scaleTracker.read()
        return generation
    }

    // MARK: Listen-back

    /// Output route chosen for the active output device: first channel and stereo.
    var outputRoute: (first: Int, stereo: Bool) {
        guard let device = activeOutput ?? preferredOutput() else { return (0, true) }
        let code = settings.outputRoutes[device.uid] ?? 0
        let first = min(code / 2, max(0, device.channelCount - 1))
        return (first, code % 2 == 0 && device.channelCount > first + 1)
    }

    /// Round-trip delay from string to speaker, in milliseconds, while listen-back runs.
    var monitorLatencyMs: Double? {
        guard monitoringOn, let i = format, let o = outputFormat, let tone = engine.tone else { return nil }
        let frames = Double(i.bufferFrames + i.deviceLatencyFrames + tone.latencySamples + engine.output.target.load()
                            + o.bufferFrames + o.deviceLatencyFrames)
        return frames / i.sampleRate * 1000
    }

    func setMonitoring(_ on: Bool) {
        guard on != monitoringOn else { return }
        monitorMessage = nil
        if on {
            if let input = activeDevice ?? devices.first(where: { $0.uid == settings.inputDeviceUID }),
               let output = preferredOutput(), input.isBuiltIn, output.isBuiltIn,
               output.name.localizedCaseInsensitiveContains("speaker") {
                monitorMessage = "The built-in mic would pick up the speakers and howl. Plug in headphones or use your interface."
                return
            }
            monitoringOn = true
            acquire()
            if status == .running { startOutput() }
        } else {
            monitoringOn = false
            stopOutput()
            release()
        }
    }

    func selectOutput(uid: String) {
        settings.outputDeviceUID = uid
        if monitoringOn { stopOutput(); startOutput() }
    }

    func selectOutputRoute(first: Int, stereo: Bool) {
        guard let device = activeOutput ?? preferredOutput() else { return }
        settings.outputRoutes[device.uid] = first * 2 + (stereo ? 0 : 1)
        engine.output.firstChannel.store(first)
        engine.output.stereo.store(stereo ? 1 : 0)
    }

    /// The sound being played; applied live while listen-back runs.
    func toneChanged(_ preset: TonePreset) {
        currentTone = preset
        engine.tone?.update(preset)
    }

    func preferredOutput() -> AudioOutputDevice? {
        let uid = settings.outputDeviceUID
        if !uid.isEmpty, let d = outputDevices.first(where: { $0.uid == uid }) { return d }
        if let id = AudioDevices.defaultOutputDeviceID(), let d = outputDevices.first(where: { $0.id == id }) { return d }
        return outputDevices.first
    }

    private func startOutput() {
        guard monitoringOn, let input = format, let device = preferredOutput() else { return }
        if device.sampleRate != input.sampleRate { AudioDevices.setSampleRate(device.id, input.sampleRate) }
        do {
            let out = try engine.output.start(device: device.id, sampleRate: input.sampleRate)
            outputFormat = out
            activeOutput = device
            let route = outputRoute
            engine.output.firstChannel.store(route.first)
            engine.output.stereo.store(route.stereo ? 1 : 0)
            engine.output.target.store(max(64, max(input.bufferFrames, out.bufferFrames)))
            engine.tone?.update(currentTone)
            engine.monitoring.store(1)
        } catch {
            monitorMessage = error.localizedDescription
            engine.monitoring.store(0)
        }
    }

    private func stopOutput() {
        engine.monitoring.store(0)
        engine.output.stop()
        outputFormat = nil
        activeOutput = nil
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
            let tracker = chordTarget
            let follower = chordFollower
            worker.onChordFrame = { frame, time in
                tracker.process(frame, time: time)
                follower.process(frame, time: time)
            }
            let scales = scaleTracker
            if !Self.demoScale {
                worker.onNote = { note, level, time in scales.process(note: note, level: level, time: time) }
            }
            worker.start()
            self.worker = worker
            status = .running
            startTimer()
            engine.tone?.update(currentTone)
            if monitoringOn { startOutput() }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func stop() {
        stopOutput()
        if recordStarted != nil {
            engine.recording.store(0)
            recordStarted = nil
            recordSamples = []
            recordingProgress = nil
            _ = worker?.stopLog()
        }
        timer?.cancel()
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
        outputDevices = AudioDevices.outputDevices()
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

    // MARK: UI updates (30 per second)

    private func startTimer() {
        timer?.cancel()
        // A main-actor task, not a run loop Timer: the "am I on the main actor" check a Timer's
        // callback needs has crashed inside the Swift runtime.
        timer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(33), tolerance: .milliseconds(2))
            }
        }
    }

    private func tick() {
        let peaks = engine.takePeaks()
        var levels = channelLevels.count == peaks.count ? channelLevels : Array(repeating: -120, count: peaks.count)
        var changed = levels.count != channelLevels.count
        for i in peaks.indices {
            let db = peaks[i] > 0 ? 20 * log10(peaks[i]) : -120
            // Fast attack, slow release, like a hardware meter.
            let next = db > levels[i] ? db : max(db, levels[i] - 2.4)
            if abs(next - levels[i]) > 0.25 { levels[i] = next; changed = true }
        }
        // Assign once, and only on a visible change, so SwiftUI doesn't redraw every tick.
        if changed { channelLevels = levels }
        if let worker {
            let latest = worker.read()
            if latest != heard { heard = latest }
        }
        let target = chordTarget.read()
        if target != targetState { targetState = target }
        let follow = chordFollower.read()
        if follow != followState { followState = follow }
        let scale = scaleTracker.read()
        if scale != scaleState { scaleState = scale }
        pumpRecording()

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
