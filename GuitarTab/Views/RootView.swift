import SwiftUI
import GuitarKit

enum AppSection: String, CaseIterable, Identifiable {
    case chords, learn, improvise, scales
    var id: String { rawValue }

    var title: String {
        switch self {
        case .chords: return "Chords"
        case .learn: return "Learn"
        case .improvise: return "Improvise"
        case .scales: return "Scales"
        }
    }

    var symbol: String {
        switch self {
        case .chords: return "guitars"
        case .learn: return "graduationcap"
        case .improvise: return "waveform.and.mic"
        case .scales: return "music.note.list"
        }
    }

    var subtitle: String {
        switch self {
        case .chords: return "Every chord, every voicing"
        case .learn: return "Play the chord shown"
        case .improvise: return "Play, and get ideas"
        case .scales: return "Any scale, any range"
        }
    }
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @State private var section: AppSection? = .chords

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $section) { item in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 13, weight: .semibold, design: .rounded))
                        Text(item.subtitle).font(.system(size: 10.5, design: .rounded)).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: item.symbol)
                }
                .padding(.vertical, 4)
                .tag(item)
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
                    case .learn: ModePlaceholderView(section: .learn, phase: 3,
                                                     detail: "Shows a random chord, listens, and moves on when you play it right. A slider sets the mix from basic to deep, unusual chords.")
                    case .improvise: ModePlaceholderView(section: .improvise, phase: 5,
                                                         detail: "Hears the chord you play and suggests 8 musical next chords: 4 basic and 4 advanced.")
                    case .scales: ModePlaceholderView(section: .scales, phase: 4,
                                                      detail: "Pick any scale and a fret range. Notes glow as you play them, then repeat or move to the next range.")
                    }
                }
                .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.2), value: section)
        }
        .tint(Theme.amber)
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
                    Text(settings.tuning.name).font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    Text(settings.tuning.notation + (settings.leftHanded ? " · Left-handed" : ""))
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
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
                .foregroundStyle(Theme.accentGradient)
            Text(section.title + " mode")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Text("Coming in phase \(phase)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.amber)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Theme.amber.opacity(0.12)))
        }
        .padding(40)
        .glassPanel(cornerRadius: 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
