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
    }
}
