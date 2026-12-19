import SwiftUI
import GuitarKit

enum ChordDisplayMode: String, CaseIterable, Identifiable {
    case fretboard = "Fretboard"
    case diagrams = "Diagrams"
    var id: String { rawValue }
}

/// Browse any chord: pick a root and a chord type, see every way to play it.
struct ChordBrowserView: View {
    @Environment(AppSettings.self) private var settings

    @State private var root = PitchClass(1)
    @State private var chordType = ChordType.named("m")
    @State private var showAllTypes = false
    @State private var category: ChordCategory = .triad
    @State private var displayMode: ChordDisplayMode = .fretboard
    @State private var voicings: [Voicing] = []
    @State private var selected = 0

    @Namespace private var rootHighlight
    @Namespace private var typeHighlight

    private var chord: Chord { Chord(root: root, type: chordType, style: settings.accidentalStyle) }
    private var voicing: Voicing? { voicings.indices.contains(selected) ? voicings[selected] : nil }
    private var voicingKey: String { "\(chord.id)|\(settings.tuningID)" }

    var body: some View {
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 18) {
                    ChordHeader(chord: chord)
                    HStack(spacing: 12) {
                        Picker("View", selection: $displayMode) {
                            ForEach(ChordDisplayMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 200)
                        Picker("Labels", selection: Bindable(settings).labelStyle) {
                            ForEach(NoteLabelStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 240)
                        Spacer(minLength: 0)
                    }
                }
                Spacer(minLength: 0)
                LegendPanel(chord: chord, voicing: voicing, tuning: settings.tuning, style: settings.labelStyle)
            }
            .padding(.top, 8)

            display
                .frame(maxWidth: .infinity)
                .frame(minHeight: 220, maxHeight: 300)
                .padding(18)
                .glassPanel(cornerRadius: 22)

            VoicingStrip(voicings: voicings, selected: $selected)

            VStack(spacing: 12) {
                RootPicker(root: $root, style: settings.accidentalStyle, namespace: rootHighlight)
                TypePicker(chordType: $chordType, showAll: $showAllTypes, category: $category, namespace: typeHighlight)
            }
            .padding(16)
            .glassPanel(cornerRadius: 22)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .task(id: voicingKey) { await loadVoicings() }
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .focusable()
        .focusEffectDisabled()
    }

    @ViewBuilder private var display: some View {
        if let voicing {
            switch displayMode {
            case .fretboard:
                FretboardView(
                    tuning: settings.tuning,
                    fretCount: settings.fretCount,
                    markers: ChordMarkers.markers(for: voicing, chord: chord, tuning: settings.tuning, style: settings.labelStyle),
                    barres: settings.labelStyle == .fingers ? voicing.barres.filter { $0.finger == 1 } : [],
                    mutedStrings: Set(voicing.frets.indices.filter { voicing.frets[$0] == nil }),
                    leftHanded: settings.leftHanded)
            case .diagrams:
                DiagramCarousel(voicings: voicings, selected: $selected, chord: chord)
            }
        } else {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(voicings.isEmpty ? "Finding voicings…" : "")
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func step(_ delta: Int) {
        guard !voicings.isEmpty else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            selected = (selected + delta + voicings.count) % voicings.count
        }
    }

    private func loadVoicings() async {
        let chord = chord
        let tuning = settings.tuning
        let result = await Task.detached(priority: .userInitiated) {
            VoicingGenerator.voicings(for: chord, tuning: tuning)
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            voicings = result
            selected = 0
        }
    }
}

/// Large chord title with its formula and notes.
struct ChordHeader: View {
    let chord: Chord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(chord.prettySymbol)
                    .font(.system(size: 50, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.accentGradient)
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: chord.symbol)
                Text(chord.displayName)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                TierBadge(tier: chord.type.tier)
            }
            HStack(spacing: 8) {
                InfoPill(title: "Symbols", value: chord.type.symbols.map { $0.isEmpty ? "maj" : $0 }.joined(separator: "  "))
                InfoPill(title: "Steps", value: chord.type.formula)
                InfoPill(title: "Notes", value: chord.notes.map(\.pretty).joined(separator: "  "))
            }
            .lineLimit(1)
        }
    }
}

struct InfoPill: View {
    let title: String
    let value: String
    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Theme.panelStroke))
    }
}

struct TierBadge: View {
    let tier: ChordTier
    var body: some View {
        Text(tier.label)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.tierColor(tier.rawValue))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Theme.tierColor(tier.rawValue).opacity(0.14)))
    }
}

/// Numbered buttons to flip between voicings, with a difficulty hint.
struct VoicingStrip: View {
    let voicings: [Voicing]
    @Binding var selected: Int
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(voicings.indices, id: \.self) { index in
                        Chip(title: "\(index + 1)", isSelected: index == selected, namespace: highlight, highlightID: "voicing", minWidth: 34) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = index }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            if voicings.indices.contains(selected) {
                let v = voicings[selected]
                HStack(spacing: 8) {
                    DifficultyMeter(value: v.difficulty)
                    Text(v.baseFret == 0 ? "Open" : "Fret \(v.baseFret)")
                        .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                .fixedSize()
            }
        }
        .frame(height: 34)
    }
}

struct DifficultyMeter: View {
    let value: Double
    var body: some View {
        let level = min(5, max(1, Int((value / 2).rounded(.up))))
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i <= level ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.1)))
                    .frame(width: 5, height: 6 + CGFloat(i) * 2.2)
            }
        }
        .frame(height: 18, alignment: .bottom)
        .help("Difficulty")
    }
}

/// All voicings as chord boxes; the selected one is lifted and lit.
struct DiagramCarousel: View {
    @Environment(AppSettings.self) private var settings
    let voicings: [Voicing]
    @Binding var selected: Int
    let chord: Chord

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(voicings.indices, id: \.self) { index in
                        let isSelected = index == selected
                        ChordDiagramView(voicing: voicings[index], chord: chord, tuning: settings.tuning,
                                         labelStyle: settings.labelStyle, leftHanded: settings.leftHanded)
                            .frame(width: 190, height: 240)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(isSelected ? Color.white.opacity(0.07) : Color.clear))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(isSelected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), lineWidth: 1.5))
                            .scaleEffect(isSelected ? 1 : 0.94)
                            .opacity(isSelected ? 1 : 0.7)
                            .id(index)
                            .onTapGesture {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = index }
                            }
                    }
                }
                .padding(.horizontal, 6)
            }
            .onChange(of: selected) { _, new in
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }
}

struct RootPicker: View {
    @Binding var root: PitchClass
    let style: AccidentalStyle
    let namespace: Namespace.ID

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PitchClass.all, id: \.self) { pc in
                Chip(title: pc.spelled(style).pretty, isSelected: pc == root, namespace: namespace, highlightID: "root", minWidth: 44) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { root = pc }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

struct TypePicker: View {
    @Binding var chordType: ChordType
    @Binding var showAll: Bool
    @Binding var category: ChordCategory
    let namespace: Namespace.ID

    private var types: [ChordType] {
        showAll ? ChordType.all.filter { $0.category == category } : ChordType.popular
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("", selection: $showAll) {
                    Text("Popular").tag(false)
                    Text("All \(ChordType.all.count)").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)

                if showAll {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(ChordCategory.allCases, id: \.self) { cat in
                                Button(cat.rawValue) {
                                    withAnimation(.easeInOut(duration: 0.2)) { category = cat }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: cat == category ? .bold : .medium, design: .rounded))
                                .foregroundStyle(cat == category ? Theme.amber : Theme.textSecondary)
                                .padding(.horizontal, 8)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(types) { type in
                        Chip(title: type.symbol.isEmpty ? "Major" : type.symbol, isSelected: type == chordType,
                             namespace: namespace, highlightID: "type", minWidth: 52) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { chordType = type }
                        }
                        .help(type.name)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showAll)
        .onChange(of: showAll) { _, all in
            if all { category = chordType.category }
        }
    }
}
