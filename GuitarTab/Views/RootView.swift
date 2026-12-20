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
            case .practice: PracticeView(section: $section)
            case .sound:
                ZStack {
                    Theme.background.ignoresSafeArea()
                    SoundBuilderView()
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Page", selection: $page) {
                    ForEach(TopPage.allCases) { p in
                        Label(p.title, systemImage: p.symbol).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
                .frame(width: 280)
            }
            if page == .practice {
                ToolbarItem(placement: .primaryAction) { ListenBackControl() }
            }
        }
        .tint(Theme.accent)
    }
}

/// Chords, the practice modes and the tuner.
struct PracticeView: View {
    @Binding var section: AppSection?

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
                    case .improvise: ModePlaceholderView(section: .improvise, phase: 5,
                                                         detail: "Hears the chord you play and suggests 8 musical next chords: 4 basic and 4 advanced.")
                    case .scales: ModePlaceholderView(section: .scales, phase: 4,
                                                      detail: "Pick any scale and a fret range. Notes glow as you play them, then repeat or move to the next range.")
                    case .tuner: TunerView()
                    }
                }
                .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.2), value: section)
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

    private let rowHeight: CGFloat = 30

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
                HStack(spacing: 8) {
                    Text(chord.prettySymbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let frets = f.frets {
                        Text(frets.map { $0.map(String.init) ?? "x" }.joined(separator: frets.contains { ($0 ?? 0) > 9 } ? "-" : ""))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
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

/// Listen back from the practice pages: on/off, and which sound you hear.
/// The same switch as on the Sound Builder page; flipping one flips the other.
struct ListenBackControl: View {
    @Environment(AudioMonitor.self) private var audio
    @Environment(ToneLibrary.self) private var tones

    var body: some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(get: { audio.monitoringOn }, set: { audio.setMonitoring($0) })) {
                Label("Listen back", systemImage: audio.monitoringOn ? "headphones.circle.fill" : "headphones")
                    .labelStyle(.titleAndIcon)
            }
            .toggleStyle(.button)
            .help(audio.monitorMessage ?? "Hear your guitar through the Sound Builder tone. Detection still uses your clean signal.")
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
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose the sound. Edit it on the Sound Builder page.")
            if audio.monitorMessage != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.second)
                    .help(audio.monitorMessage ?? "")
            }
        }
    }

    @ViewBuilder private func check(_ name: String, _ on: Bool) -> some View {
        if on { Label(name, systemImage: "checkmark") } else { Text(name) }
    }
}
