import SwiftUI
import Observation
import GuitarKit

/// What the dots on the fretboard show.
enum NoteLabelStyle: String, CaseIterable, Identifiable {
    case fingers, intervals, notes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fingers: return "Fingers"
        case .intervals: return "Intervals"
        case .notes: return "Notes"
        }
    }
}

/// User preferences, saved between launches.
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var tuningID: String { didSet { defaults.set(tuningID, forKey: Keys.tuning) } }
    var leftHanded: Bool { didSet { defaults.set(leftHanded, forKey: Keys.leftHanded) } }
    var accidentalStyle: AccidentalStyle { didSet { defaults.set(accidentalStyle.rawValue, forKey: Keys.accidentals) } }
    var labelStyle: NoteLabelStyle { didSet { defaults.set(labelStyle.rawValue, forKey: Keys.labels) } }
    var fretCount: Int { didSet { defaults.set(fretCount, forKey: Keys.fretCount) } }
    /// Play chords and scales back as sound. Off by default.
    var playbackEnabled: Bool { didSet { defaults.set(playbackEnabled, forKey: Keys.playback) } }
    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) } }
    var fretboardShade: FretboardShade { didSet { defaults.set(fretboardShade.rawValue, forKey: Keys.fretboardShade) } }
    /// The input the player chose, by Core Audio UID. Empty means the system default input.
    var inputDeviceUID: String { didSet { defaults.set(inputDeviceUID, forKey: Keys.inputDevice) } }
    /// Input channel on that device, 0-based, remembered per device.
    var inputChannels: [String: Int] { didSet { defaults.set(inputChannels, forKey: Keys.inputChannels) } }
    /// Noise gate in dBFS: quieter input is ignored, so hum and room noise don't read as notes.
    var noiseGateDB: Double { didSet { defaults.set(noiseGateDB, forKey: Keys.noiseGate) } }
    /// Where listen-back plays, by Core Audio UID. Empty means the system output.
    var outputDeviceUID: String { didSet { defaults.set(outputDeviceUID, forKey: Keys.outputDevice) } }
    /// Output channels per device: first channel × 2, plus 1 for mono.
    var outputRoutes: [String: Int] { didSet { defaults.set(outputRoutes, forKey: Keys.outputRoutes) } }
    /// Tuning reference for A4, in Hz.
    var a4Reference: Double { didSet { defaults.set(a4Reference, forKey: Keys.a4) } }
    /// Learn mode's Basic (0) ↔ Advanced (1) mix.
    var learnLevel: Double { didSet { defaults.set(learnLevel, forKey: Keys.learnLevel) } }
    /// Learn mode shows the shape; off = name only, to test yourself.
    var learnShowShape: Bool { didSet { defaults.set(learnShowShape, forKey: Keys.learnShowShape) } }
    /// Learn mode's Level Up: every 10 in a streak nudges the mix toward Advanced.
    var learnLevelUp: Bool { didSet { defaults.set(learnLevelUp, forKey: Keys.learnLevelUp) } }

    /// Scale mode: the scale and fret range to practise.
    var scaleRoot: Int { didSet { defaults.set(scaleRoot, forKey: Keys.scaleRoot) } }
    var scaleTypeID: String { didSet { defaults.set(scaleTypeID, forKey: Keys.scaleType) } }
    var scaleLowFret: Int { didSet { defaults.set(scaleLowFret, forKey: Keys.scaleLowFret) } }
    var scaleHighFret: Int { didSet { defaults.set(scaleHighFret, forKey: Keys.scaleHighFret) } }
    /// After a range is played through: move to the next one, or repeat it.
    var scaleMovesOn: Bool { didSet { defaults.set(scaleMovesOn, forKey: Keys.scaleMovesOn) } }
    var scaleOrder: RangeOrder { didSet { defaults.set(scaleOrder.rawValue, forKey: Keys.scaleOrder) } }
    /// Dots show note names or intervals (scales have no set fingering).
    var scaleShowsIntervals: Bool { didSet { defaults.set(scaleShowsIntervals, forKey: Keys.scaleShowsIntervals) } }
    /// Show every place each note can be played, not just the one path in the tab.
    var scaleShowsAll: Bool { didSet { defaults.set(scaleShowsAll, forKey: Keys.scaleShowsAll) } }
    var scaleFavorites: [String] { didSet { defaults.set(scaleFavorites, forKey: Keys.scaleFavorites) } }
    /// Times through the range before it's done: 1 is low to high, 2 there and back, 4 twice.
    var scaleRuns: Int { didSet { defaults.set(scaleRuns, forKey: Keys.scaleRuns) } }
    /// Scale mode's metronome: beats per minute, beats in a bar, clicks in a beat, loudness 0…1.
    var metronomeTempo: Int { didSet { defaults.set(metronomeTempo, forKey: Keys.metronomeTempo) } }
    var metronomeBeats: Int { didSet { defaults.set(metronomeBeats, forKey: Keys.metronomeBeats) } }
    var metronomeSubdivision: Int { didSet { defaults.set(metronomeSubdivision, forKey: Keys.metronomeSubdivision) } }
    var metronomeVolume: Double { didSet { defaults.set(metronomeVolume, forKey: Keys.metronomeVolume) } }

    var tuning: Tuning { Tuning.preset(id: tuningID) ?? .standard }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tuningID = defaults.string(forKey: Keys.tuning) ?? Tuning.standard.id
        leftHanded = defaults.bool(forKey: Keys.leftHanded)
        accidentalStyle = AccidentalStyle(rawValue: defaults.string(forKey: Keys.accidentals) ?? "") ?? .sharps
        labelStyle = NoteLabelStyle(rawValue: defaults.string(forKey: Keys.labels) ?? "") ?? .fingers
        let savedFrets = defaults.integer(forKey: Keys.fretCount)
        fretCount = savedFrets == 0 ? 17 : savedFrets
        playbackEnabled = defaults.bool(forKey: Keys.playback)
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        fretboardShade = FretboardShade(rawValue: defaults.string(forKey: Keys.fretboardShade) ?? "") ?? .light
        inputDeviceUID = defaults.string(forKey: Keys.inputDevice) ?? ""
        inputChannels = defaults.dictionary(forKey: Keys.inputChannels) as? [String: Int] ?? [:]
        noiseGateDB = defaults.object(forKey: Keys.noiseGate) as? Double ?? -50
        a4Reference = defaults.object(forKey: Keys.a4) as? Double ?? 440
        outputDeviceUID = defaults.string(forKey: Keys.outputDevice) ?? ""
        outputRoutes = defaults.dictionary(forKey: Keys.outputRoutes) as? [String: Int] ?? [:]
        learnLevel = defaults.object(forKey: Keys.learnLevel) as? Double ?? 0.15
        learnShowShape = defaults.object(forKey: Keys.learnShowShape) as? Bool ?? true
        learnLevelUp = defaults.object(forKey: Keys.learnLevelUp) as? Bool ?? false
        scaleRoot = defaults.object(forKey: Keys.scaleRoot) as? Int ?? 9
        let savedScale = defaults.string(forKey: Keys.scaleType) ?? ""
        scaleTypeID = ScaleType.byID[savedScale] == nil ? "minorPent" : savedScale
        scaleLowFret = defaults.object(forKey: Keys.scaleLowFret) as? Int ?? 5
        scaleHighFret = defaults.object(forKey: Keys.scaleHighFret) as? Int ?? 8
        scaleMovesOn = defaults.object(forKey: Keys.scaleMovesOn) as? Bool ?? false
        scaleOrder = RangeOrder(rawValue: defaults.string(forKey: Keys.scaleOrder) ?? "") ?? .downThenUp
        scaleShowsIntervals = defaults.bool(forKey: Keys.scaleShowsIntervals)
        scaleShowsAll = defaults.bool(forKey: Keys.scaleShowsAll)
        scaleFavorites = defaults.stringArray(forKey: Keys.scaleFavorites) ?? []
        scaleRuns = max(1, defaults.object(forKey: Keys.scaleRuns) as? Int ?? 4)
        metronomeTempo = defaults.object(forKey: Keys.metronomeTempo) as? Int ?? 80
        metronomeBeats = defaults.object(forKey: Keys.metronomeBeats) as? Int ?? 4
        metronomeSubdivision = defaults.object(forKey: Keys.metronomeSubdivision) as? Int ?? 1
        metronomeVolume = defaults.object(forKey: Keys.metronomeVolume) as? Double ?? 0.6
    }

    private enum Keys {
        static let tuning = "tuning"
        static let leftHanded = "leftHanded"
        static let accidentals = "accidentals"
        static let labels = "noteLabels"
        static let fretCount = "fretCount"
        static let playback = "playbackEnabled"
        static let appearance = "appearance"
        static let fretboardShade = "fretboardShade"
        static let inputDevice = "inputDeviceUID"
        static let inputChannels = "inputChannels"
        static let noiseGate = "noiseGateDB"
        static let a4 = "a4Reference"
        static let outputDevice = "outputDeviceUID"
        static let outputRoutes = "outputRoutes"
        static let learnLevel = "learnLevel"
        static let learnShowShape = "learnShowShape"
        static let learnLevelUp = "learnLevelUp"
        static let scaleRoot = "scaleRoot"
        static let scaleType = "scaleTypeID"
        static let scaleLowFret = "scaleLowFret"
        static let scaleHighFret = "scaleHighFret"
        static let scaleMovesOn = "scaleMovesOn"
        static let scaleOrder = "scaleOrder"
        static let scaleShowsIntervals = "scaleShowsIntervals"
        static let scaleShowsAll = "scaleShowsAll"
        static let scaleFavorites = "scaleFavorites"
        static let scaleRuns = "scaleRuns"
        static let metronomeTempo = "metronomeTempo"
        static let metronomeBeats = "metronomeBeats"
        static let metronomeSubdivision = "metronomeSubdivision"
        static let metronomeVolume = "metronomeVolume"
    }
}
