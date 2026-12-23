import AppKit
import SwiftUI

/// Layout check without screen recording: `--layout-snapshots <folder>` sizes the main window
/// to its minimum and to 1440×900, visits every page, saves what the window draws as PNGs,
/// then quits. The app draws its own window, so no permission is needed.
@MainActor
enum LayoutSnapshots {
    static let pages = ["chords", "learn", "improvise", "improvise-demo", "scales", "tuner", "sound"]

    static func runIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--layout-snapshots"), i + 1 < args.count else { return }
        // Otherwise AppKit can take the folder for a document to open, and no window appears.
        // Set as if on the command line, because AppKit registers its own default over ours.
        let defaults = UserDefaults.standard
        var given = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        given["NSTreatUnknownArgumentsAsOpen"] = "NO"
        defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(given, forName: UserDefaults.argumentDomain)
        let dir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath, isDirectory: true)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(for: .seconds(2))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { NSApp.terminate(nil); return }
            var log = ""
            for (name, size) in [("min", window.contentMinSize), ("1440x900", NSSize(width: 1440, height: 900))] {
                window.setContentSize(NSSize(width: max(size.width, window.contentMinSize.width),
                                             height: max(size.height, window.contentMinSize.height)))
                log += "\(name): content \(Int(window.contentLayoutRect.width))×\(Int(window.contentLayoutRect.height)), min \(Int(window.contentMinSize.width))×\(Int(window.contentMinSize.height))\n"
                for page in pages {
                    if page == "improvise-demo" {
                        // Improvise with a chord played, to see the eight ideas filled in.
                        NotificationCenter.default.post(name: .layoutSnapshotDemo, object: nil)
                        try? await Task.sleep(for: .milliseconds(2500))
                    } else {
                        NotificationCenter.default.post(name: .layoutSnapshotSelect, object: page)
                        try? await Task.sleep(for: .milliseconds(1200))
                    }
                    let view = window.contentView?.superview ?? window.contentView
                    guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name)-\(page).png"))
                }
            }
            try? log.write(to: dir.appendingPathComponent("sizes.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}

extension Notification.Name {
    static let layoutSnapshotSelect = Notification.Name("layoutSnapshotSelect")
    static let layoutSnapshotDemo = Notification.Name("layoutSnapshotDemo")
}
