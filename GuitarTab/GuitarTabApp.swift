import SwiftUI
import AppKit
import GuitarKit

@main
struct GuitarTabApp: App {
    @State private var settings: AppSettings
    @State private var audio: AudioMonitor

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _audio = State(initialValue: AudioMonitor(settings: settings))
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
        }
    }
}
