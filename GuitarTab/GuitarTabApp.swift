import SwiftUI
import AppKit
import GuitarKit

@main
struct GuitarTabApp: App {
    @State private var settings: AppSettings
    @State private var audio: AudioMonitor
    @State private var tones: ToneLibrary
    @State private var favorites = Favorites()

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        let audio = AudioMonitor(settings: settings)
        _audio = State(initialValue: audio)
        _tones = State(initialValue: ToneLibrary(audio: audio))
    }

    /// Settings the detectors depend on.
    private var listeningSettings: [String] {
        [settings.tuningID, "\(settings.noiseGateDB)", "\(settings.a4Reference)", settings.accidentalStyle.rawValue]
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(audio)
                .environment(tones)
                .environment(favorites)
                .onChange(of: listeningSettings) { audio.settingsChanged() }
                .frame(minWidth: 1320, minHeight: 880)
                .onChange(of: settings.appearance, initial: true) { _, mode in
                    // Setting the app's appearance switches every window, including Settings.
                    switch mode {
                    case .system: NSApp.appearance = nil
                    case .light: NSApp.appearance = NSAppearance(named: .aqua)
                    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))

        Settings {
            SettingsView()
                .environment(settings)
                .environment(audio)
                .environment(favorites)
        }
    }
}
