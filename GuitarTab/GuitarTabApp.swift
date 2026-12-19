import SwiftUI
import GuitarKit

@main
struct GuitarTabApp: App {
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .frame(minWidth: 1100, minHeight: 760)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))

        Settings {
            SettingsView()
                .environment(settings)
                .preferredColorScheme(.dark)
        }
    }
}
