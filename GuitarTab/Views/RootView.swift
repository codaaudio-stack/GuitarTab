import SwiftUI
import GuitarKit

enum AppSection: String, CaseIterable, Identifiable {
    case chords, learn, improvise, scales, tuner
    var id: String { rawValue }

    var title: String {
        switch self {
        case .chords: return "Chords"
        case .learn: return "Learn"
        case .improvise: return "Improvise"
        case .scales: return "Scales"
        case .tuner: return "Tuner"
        }
    }

    var symbol: String {
        switch self {
        case .chords: return "guitars"
        case .learn: return "graduationcap"
        case .improvise: return "waveform.and.mic"
        case .scales: return "music.note.list"
        case .tuner: return "tuningfork"
        }
    }

    var subtitle: String {
        switch self {
        case .chords: return "Every chord, every voicing"
        case .learn: return "Play the chord shown"
        case .improvise: return "Play, and get ideas"
        case .scales: return "Any scale, any range"
        case .tuner: return "Tune up and check your input"
        }
    }
}

/// The two top-level pages, switched from the toolbar.
enum TopPage: String, CaseIterable, Identifiable {
    case practice, sound
    var id: String { rawValue }
    var title: String { self == .practice ? "Practice" : "Sound Builder" }
    var symbol: String { self == .practice ? "guitars" : "slider.vertical.3" }
}

struct RootView: View {
    @State private var page: TopPage = .practice
    @State private var section: AppSection? = .chords

    var body: some View {
        Group {
            switch page {
            case .practice: PracticeView(section: $section, page: $page)
            case .sound:
                ZStack {
                    Theme.background.ignoresSafeArea()
                    SoundBuilderView()
                }
                .modifier(TopToolbar(page: $page, showPills: false))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .layoutSnapshotSelect)) { note in
            guard let name = note.object as? String else { return }
            if name == "sound" { page = .sound; return }
            page = .practice
            section = AppSection(rawValue: name) ?? .chords
        }
        .tint(Theme.accent)
    }
}

/// Chords, the practice modes and the tuner.
struct PracticeView: View {
    @Binding var section: AppSection?
    @Environment(\.colorScheme) private var scheme
    @Binding var page: TopPage

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(AppSection.allCases) { item in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 13, weight: .semibold))
                            Text(item.subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: item.symbol)
                    }
                    .padding(.vertical, 4)
                    .tag(item)
                }
                FavoritesSidebarSection { section = .chords }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .scrollContentBackground(scheme == .dark ? .hidden : .automatic)
            .background(scheme == .dark ? Theme.sidebarDark : Color.clear)
            .safeAreaInset(edge: .bottom) {
                TuningBadge()
                    .padding(12)
            }
        } detail: {
            ZStack {
                Theme.background.ignoresSafeArea()
                Group {
                    switch section ?? .chords {
                    case .chords: ChordBrowserView()
                    case .learn: LearnView()
                    case .improvise: ImproviseView()
                    case .scales: ModePlaceholderView(section: .scales, phase: 4,
                                                      detail: "Pick any scale and a fret range. Notes glow as you play them, then repeat or move to the next range.")
                    case .tuner: TunerView()
                    }
                }
                .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.2), value: section)
            // On the detail column, so the switch starts at the page's leading edge and the
            // pills keep its trailing edge.
            .modifier(TopToolbar(page: $page, showPills: true))
        }
    }
}

/// Shows the active tuning in the sidebar; click to open Settings.
struct TuningBadge: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        SettingsLink {
            HStack(spacing: 8) {
                Image(systemName: "tuningfork")
                VStack(alignment: .leading, spacing: 0) {
                    Text(settings.tuning.name).font(.system(size: 11.5, weight: .semibold))
                    Text(settings.tuning.notation + (settings.leftHanded ? " · Left-handed" : ""))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ModePlaceholderView: View {
    let section: AppSection
    let phase: Int
    let detail: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: section.symbol)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Theme.accent)
            Text(section.title + " mode")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Text("Coming in phase \(phase)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Theme.accent.opacity(0.12)))
        }
        .padding(40)
        .glassPanel(cornerRadius: 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


/// "Favorite chords" in the sidebar: a folder that opens downward and scrolls once it's long.
/// Clicking a chord opens it on the Chords page, in its saved shape.
struct FavoritesSidebarSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Favorites.self) private var favorites
    let showChords: () -> Void
    @AppStorage("favoritesExpanded") private var expanded = true
    @State private var confirmClear = false

    private let rowHeight: CGFloat = 38

    var body: some View {
        Section(isExpanded: $expanded) {
            if favorites.items.isEmpty {
                Text("Tap the heart on any chord to keep it here.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(favorites.items) { f in
                            row(f)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(CGFloat(favorites.items.count), 8) * rowHeight)
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: "heart.fill").foregroundStyle(Theme.third)
                Text("Favorite chords")
                Spacer()
                if !favorites.items.isEmpty {
                    Text("\(favorites.items.count)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    @ViewBuilder private func row(_ f: FavoriteChord) -> some View {
        if let chord = f.chord(style: settings.accidentalStyle) {
            Button {
                favorites.requestOpen(f)
                showChords()
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(chord.prettySymbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if let frets = f.frets {
                        Text(frets.map { $0.map(String.init) ?? "x" }.joined(separator: " "))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .frame(height: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(chord.displayName)
            .contextMenu {
                Button("Remove from favorites", role: .destructive) { favorites.remove(f) }
                Divider()
                Button("Remove all favorites…", role: .destructive) { confirmClear = true }
            }
            .confirmationDialog("Remove all \(favorites.items.count) favorite chords?", isPresented: $confirmClear) {
                Button("Remove all", role: .destructive) { favorites.removeAll() }
            }
        }
    }
}

/// The top bar: the Practice / Sound Builder switch at the leading edge, lined up with the
/// page title, and on the practice pages your input and listen back at the trailing edge.
/// macOS packs leading and action items together, so switch and pills are one item as wide
/// as the page's content, with a spacer between: what's drawn is also what's clickable.
struct TopToolbar: ViewModifier {
    @Binding var page: TopPage
    let showPills: Bool
    @State private var contentWidth: CGFloat = 0

    /// The pages' content is inset 28 pt on both sides.
    private static let inset: CGFloat = 28

    private var bar: some View {
        HStack(spacing: 0) {
            Picker("Page", selection: $page) {
                ForEach(TopPage.allCases) { p in
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.titleAndIcon)
            .labelsHidden()
            .frame(width: 280)
            if showPills {
                Spacer(minLength: 16)
                ToolbarStatus()
            }
        }
        .frame(width: showPills ? max(contentWidth - 2 * Self.inset, 600) : 280)
        // The toolbar's own leading inset puts the item ~12 pt right of the page title.
        .padding(.leading, -12)
    }

    func body(content: Content) -> some View {
        Group {
            if #available(macOS 26, *) {
                content.toolbar {
                    ToolbarItem(placement: .navigation) { bar }
                        .sharedBackgroundVisibility(.hidden)
                }
            } else {
                content.toolbar {
                    ToolbarItem(placement: .navigation) { bar }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
    }
}

struct ToolbarStatus: View {
    var body: some View {
        HStack(spacing: 8) {
            ToolbarInputPill()
            ListenBackControl()
        }
    }
}

/// A capsule the same height as the page switch, for toolbar controls.
private struct ToolbarPill: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Theme.control))
            .overlay(Capsule().strokeBorder(Theme.panelStroke, lineWidth: 1))
    }
}

/// The input in use, its channel and level. Opens Settings → Audio.
struct ToolbarInputPill: View {
    @Environment(AudioMonitor.self) private var audio

    var body: some View {
        SettingsLink {
            HStack(spacing: 8) {
                Image(systemName: audio.activeDevice?.isBuiltIn == false ? "cable.connector" : "mic")
                    .foregroundStyle(Theme.accent)
                Text(audio.activeDevice?.name ?? "No input")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if let device = audio.activeDevice, device.channelCount > 1, device.channelNames.indices.contains(audio.channel) {
                    Text(device.channelNames[audio.channel])
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                LevelMeter(db: audio.level).frame(width: 60, height: 6)
            }
            .fixedSize()
            .modifier(ToolbarPill())
        }
        .buttonStyle(.plain)
        .help("Your input. Choose it in Settings → Audio")
    }
}

/// Listen back from the practice pages: on/off, and which sound you hear.
/// The same switch as on the Sound Builder page; flipping one flips the other.
struct ListenBackControl: View {
    @Environment(AudioMonitor.self) private var audio
    @Environment(ToneLibrary.self) private var tones

    var body: some View {
        HStack(spacing: 10) {
            Button { audio.setMonitoring(!audio.monitoringOn) } label: {
                HStack(spacing: 6) {
                    Image(systemName: audio.monitoringOn ? "headphones.circle.fill" : "headphones")
                    Text("Listen back")
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(audio.monitoringOn ? Theme.accent : Theme.textPrimary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(audio.monitorMessage ?? "Hear your guitar through the Sound Builder tone. Detection still uses your clean signal.")
            if audio.monitorMessage != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.second)
                    .help(audio.monitorMessage ?? "")
            }
            Divider().frame(height: 14)
            Menu {
                Section("Factory") {
                    ForEach(tones.factory) { p in
                        Button { tones.select(p.id) } label: { check(p.name, p.id == tones.selectedID) }
                    }
                }
                if !tones.userPresets.isEmpty {
                    Section("Yours") {
                        ForEach(tones.userPresets) { p in
                            Button { tones.select(p.id) } label: { check(p.name, p.id == tones.selectedID) }
                        }
                    }
                }
            } label: {
                Text(tones.current.name + (tones.isModified ? " (edited)" : ""))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose the sound. Edit it on the Sound Builder page.")
        }
        .fixedSize()
        .modifier(ToolbarPill())
    }

    @ViewBuilder private func check(_ name: String, _ on: Bool) -> some View {
        if on { Label(name, systemImage: "checkmark") } else { Text(name) }
    }
}
