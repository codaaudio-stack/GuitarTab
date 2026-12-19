import SwiftUI
import AppKit
import GuitarKit

@main
struct GuitarTabApp: App {
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .frame(minWidth: 1100, minHeight: 840)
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
        }
    }
}
