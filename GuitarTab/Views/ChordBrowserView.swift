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
    @Environment(Favorites.self) private var favorites
    @Environment(AudioMonitor.self) private var audio
    /// Listening to check the chord on screen.
    @State private var checking = false
    @State private var targetGeneration = -1
    @State private var correct = false

    @State private var root = PitchClass(1)
    /// Lowest note when it isn't the root (inversions and slash chords).
    @State private var bass: PitchClass? = nil
    @State private var chordType = ChordType.named("m")
    @State private var displayMode: ChordDisplayMode = .fretboard
    @State private var voicings: [Voicing] = []
    @State private var selected = 0
    /// Set when opening a favorite: the bass to keep through the root change, and the shape to select.
    @State private var keepBass: PitchClass?? = nil
    @State private var pendingFrets: [Int?]?

    @Namespace private var rootHighlight
    @Namespace private var typeHighlight

    private var chord: Chord {
        Chord(root: root, type: chordType, style: settings.accidentalStyle).withBass(bass, style: settings.accidentalStyle)
    }
    private var voicing: Voicing? { voicings.indices.contains(selected) ? voicings[selected] : nil }
    private var voicingKey: String { "\(chord.id)|\(settings.tuningID)" }

    var body: some View {
        VStack(spacing: 18) {
            // Fixed-height header: the key grows sideways (extra columns), never taller,
            // so the fretboard below keeps its size and position.
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 18) {
                    ChordHeader(chord: chord)
                    HStack(spacing: 12) {
                        Picker("View", selection: $displayMode) {
                            ForEach(ChordDisplayMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 156)
                        Picker("Labels", selection: Bindable(settings).labelStyle) {
                            ForEach(NoteLabelStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 204)
                        Toggle(isOn: Binding(get: { favorites.contains(chord, voicing) },
                                             set: { _ in favorites.toggle(chord, voicing) })) {
                            Image(systemName: favorites.contains(chord, voicing) ? "heart.fill" : "heart")
                                .frame(width: 18)
                        }
                        .toggleStyle(.button)
                        .tint(Theme.third)
                        .help("Favorite this chord in this shape")
                        Toggle(isOn: $checking) {
                            Label("Check my playing", systemImage: checking ? "ear.fill" : "ear")
                        }
                        .toggleStyle(.button)
                        .tint(Theme.fifth)
                        .help("Listen and tell me if I'm playing this chord right")
                        Spacer(minLength: 0)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                LegendPanel(chord: chord, voicing: voicing, tuning: settings.tuning, style: settings.labelStyle)
            }
            .frame(height: LegendPanel.maxHeight, alignment: .top)
            .padding(.top, 8)

            display
                .frame(maxWidth: .infinity)
                .frame(height: 270)
                .padding(18)
                .glassPanel(cornerRadius: 22)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.fifth, lineWidth: correct ? 3 : 0)
                        .shadow(color: Theme.fifth.opacity(correct ? 0.6 : 0), radius: 12))
                .overlay(alignment: .bottomTrailing) {
                    if checking {
                        ChordCheckBar(chord: chord, state: audio.targetState, correct: correct, status: audio.status)
                            .padding(12)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: checking)
                .animation(.easeOut(duration: 0.25), value: correct)

            VoicingStrip(voicings: voicings, selected: $selected)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassPanel(cornerRadius: 16)

            VStack(spacing: 12) {
                RootPicker(root: $root, style: settings.accidentalStyle, namespace: rootHighlight)
                Divider()
                TypePicker(chordType: $chordType, namespace: typeHighlight)
                Divider()
                BassPicker(chord: chord, bass: $bass, style: settings.accidentalStyle)
            }
            .padding(18)
            .frame(maxHeight: .infinity, alignment: .top)
            .glassPanel(cornerRadius: 22)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        // On the page itself: shortcuts on the strip's own arrow buttons didn't fire reliably.
        .background {
            Group {
                Button("") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
        .task(id: voicingKey) { await loadVoicings() }
        .onChange(of: checking) { _, on in
            if on { audio.acquire(); listen() } else { stopListening() }
        }
        .onChange(of: chord.id) { _, _ in if checking { listen() } }
        .onChange(of: voicing) { _, v in if checking { audio.setChordShape(v) } }
        .onChange(of: audio.targetState.matched) { _, matched in
            guard checking, matched, audio.targetState.generation == targetGeneration else { return }
            correct = true
            let mine = targetGeneration
            Task {
                // Show it, then listen again so the chord can be practised over and over.
                try? await Task.sleep(for: .milliseconds(1500))
                guard checking, mine == targetGeneration else { return }
                listen()
            }
        }
        .onDisappear { if checking { stopListening() } }
        .onAppear { if let f = favorites.takePendingOpen() { open(f) } }
        .onChange(of: favorites.openRequests) { _, _ in if let f = favorites.takePendingOpen() { open(f) } }
        .onChange(of: root) { _, _ in
            if let k = keepBass { bass = k; keepBass = nil } else { bass = nil }
        }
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
            selected = pendingFrets.flatMap { f in result.firstIndex { $0.frets == f } } ?? 0
            pendingFrets = nil
        }
    }

    private func listen() {
        correct = false
        targetGeneration = audio.setChordTarget(chord)
        audio.setChordShape(voicing)
    }

    private func stopListening() {
        correct = false
        audio.clearChordTarget(ifGeneration: targetGeneration)
        audio.release()
    }

    /// Shows a favorite: its root, type, bass and the saved shape.
    private func open(_ f: FavoriteChord) {
        guard let c = f.chord(style: settings.accidentalStyle) else { return }
        let newBass = c.bass?.pitchClass
        if c.root.pitchClass != root { keepBass = .some(newBass) }
        root = c.root.pitchClass
        chordType = c.type
        bass = newBass
        if let frets = f.frets, let i = voicings.firstIndex(where: { $0.frets == frets }), c.id == chord.id {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = i }
        } else {
            pendingFrets = f.frets
        }
    }
}

/// Large chord title with its formula and notes.
struct ChordHeader: View {
    let chord: Chord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(chord.prettySymbol)
                .font(.system(size: 54, weight: .semibold))
                .tracking(-1)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: chord.symbol)
            HStack(spacing: 10) {
                Text(chord.displayName + (chord.inversionName.map { " · " + $0 } ?? ""))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                TierBadge(tier: chord.type.tier)
            }
            HStack(spacing: 8) {
                InfoPill(title: "Symbols", value: chord.type.symbols.map { $0.isEmpty ? "maj" : $0 }.joined(separator: "  "))
                InfoPill(title: "Steps", value: chord.type.formula)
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
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.control))
        .overlay(Capsule().strokeBorder(Theme.panelStroke))
    }
}

struct TierBadge: View {
    let tier: ChordTier
    var body: some View {
        Text(tier.label)
            .font(.system(size: 11, weight: .bold))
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

    private func step(_ delta: Int) {
        guard !voicings.isEmpty else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            selected = (selected + delta + voicings.count) % voicings.count
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            StepButton(symbol: "chevron.left", help: "Previous voicing (←)") { step(-1) }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(voicings.indices, id: \.self) { index in
                            Chip(title: "\(index + 1)", isSelected: index == selected, namespace: highlight, highlightID: "voicing", minWidth: 34) {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = index }
                            }
                            .id(index)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onChange(of: selected) { _, new in
                    withAnimation { proxy.scrollTo(new, anchor: .center) }
                }
            }
            StepButton(symbol: "chevron.right", help: "Next voicing (→)") { step(1) }
            if voicings.indices.contains(selected) {
                let v = voicings[selected]
                HStack(spacing: 10) {
                    Text(v.spacedShape)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                        .help("Fret per string, low E to high E. x = don't play, 0 = open")
                    DifficultyMeter(value: v.difficulty)
                    Text(v.baseFret == 0 ? "Open" : "Fret \(v.baseFret)")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                .fixedSize()
            }
        }
        .frame(height: 38)
    }
}

private struct StepButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.controlText)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.control))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.panelStroke))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct DifficultyMeter: View {
    let value: Double
    var body: some View {
        let level = min(5, max(1, Int((value / 2).rounded(.up))))
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i <= level ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.panelStroke))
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
                                         labelStyle: settings.labelStyle, leftHanded: settings.leftHanded,
                                         palette: settings.fretboardShade.palette)
                            .frame(width: 190, height: 240)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(isSelected ? Theme.panel : Color.clear))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.clear), lineWidth: 1.5))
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
        PickerRow(title: "Root") {
            HStack(spacing: 4) {
                ForEach(PitchClass.all, id: \.self) { pc in
                    Chip(title: pc.spelled(style).pretty, isSelected: pc == root, namespace: namespace, highlightID: "root", minWidth: 52) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { root = pc }
                    }
                }
            }
        }
    }
}

/// A row of the chord picker: a small caps title in a fixed column, then its chips, so every
/// row's chips start at the same place.
struct PickerRow<Content: View>: View {
    static var labelWidth: CGFloat { 92 }
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: Self.labelWidth, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
    }
}

/// Every chord type, always visible, grouped by family.
struct TypePicker: View {
    @Binding var chordType: ChordType
    let namespace: Namespace.ID


    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ChordCategory.allCases, id: \.self) { category in
                        let types = ChordType.all.filter { $0.category == category }
                        if !types.isEmpty {
                            HStack(alignment: .top, spacing: 10) {
                                Text(category.rawValue.uppercased())
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(0.6)
                                    .foregroundStyle(Theme.textSecondary)
                                    .frame(width: 92, alignment: .leading)
                                    .padding(.top, 11)
                                // Flows left to right; each chip is as wide as its name, never wrapped.
                                FlowLayout(spacing: 4) {
                                    ForEach(types) { type in
                                        Chip(title: type.symbol.isEmpty ? "Major" : type.symbol, isSelected: type == chordType,
                                             namespace: namespace, highlightID: "type", minWidth: 66) {
                                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { chordType = type }
                                        }
                                        .help("\(type.name) · \(type.tier.label)")
                                    }
                                }
                            }
                            .id(category)
                        }
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 6)
            }
            // Fill whatever height the window leaves, so less scrolling is needed.
            .frame(minHeight: 150, maxHeight: .infinity)
            .onAppear { proxy.scrollTo(chordType.category, anchor: .top) }
        }
    }
}

/// Choose the lowest note: the root, another chord tone (an inversion) or any other note (a slash chord).
struct BassPicker: View {
    let chord: Chord
    @Binding var bass: PitchClass?
    let style: AccidentalStyle
    @Namespace private var highlight

    private var tones: [(Interval, SpelledNote)] {
        Array(zip(chord.type.intervals, chord.rootPosition.notes)).filter { $0.0.degree != 1 }
    }

    private var otherNotes: [PitchClass] {
        let used = chord.rootPosition.pitchClasses
        return PitchClass.all.filter { !used.contains($0) }
    }

    private func inversionLabel(_ interval: Interval) -> String {
        switch (interval.degree - 1) % 7 + 1 {
        case 3: return "1st inv"
        case 5: return "2nd inv"
        case 7: return "3rd inv"
        default: return interval.description
        }
    }

    var body: some View {
        PickerRow(title: "Bass") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Chip(title: "Root (\(chord.root.pretty))", isSelected: bass == nil, namespace: highlight, highlightID: "bass") {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { bass = nil }
                    }
                    ForEach(tones, id: \.1) { interval, note in
                        Chip(title: "/\(note.pretty)  \(inversionLabel(interval))", isSelected: bass == note.pitchClass,
                             namespace: highlight, highlightID: "bass") {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { bass = note.pitchClass }
                        }
                    }
                    Menu {
                        ForEach(otherNotes, id: \.self) { pc in
                            Button("/" + pc.spelled(style).pretty) { bass = pc }
                        }
                    } label: {
                        let isSlash = bass.map { !chord.rootPosition.pitchClasses.contains($0) } ?? false
                        Text(isSlash ? "Slash /\(chord.bass?.pretty ?? "")" : "Other bass…")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(bass.map { !chord.rootPosition.pitchClasses.contains($0) } ?? false ? Theme.accent.opacity(0.15) : Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.panelStroke))
                }
                .padding(.vertical, 2)
            }
        }
    }
}

/// While checking in the Chords page: each chord tone lights up as it's heard, then what's
/// missing or wrong, or a tick when the chord is right.
struct ChordCheckBar: View {
    @Environment(AppSettings.self) private var settings
    let chord: Chord
    let state: ChordTargetTracker.State
    let correct: Bool
    let status: AudioMonitor.Status

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(Array(chord.notes.enumerated()), id: \.offset) { i, note in
                    NoteChip(name: note.description, step: chord.type.intervals[i].description,
                             heard: state.heard.contains(note.pitchClass) || correct,
                             missing: state.playing && state.missing.contains(note.pitchClass))
                        .scaleEffect(0.85)
                }
            }
            message
                .font(.system(size: 13, weight: .semibold))
                .frame(minWidth: 150, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.panelStroke))
    }

    @ViewBuilder private var message: some View {
        let style = settings.accidentalStyle
        if case .denied = status {
            Label("Microphone access is off", systemImage: "mic.slash").foregroundStyle(Theme.second)
        } else if case .failed = status {
            Label("Input unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.second)
        } else if correct {
            Label("Correct!", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.fifth)
        } else if !state.playing {
            Label("Play it", systemImage: "waveform").foregroundStyle(Theme.textSecondary)
        } else if !state.extra.isEmpty {
            Label("Wrong: " + state.extra.sorted().map { chord.spelledNote(for: $0, style: style).description }.joined(separator: ", "),
                  systemImage: "xmark.circle.fill").foregroundStyle(Theme.third)
        } else if !state.missing.isEmpty {
            Label("Missing: " + state.missing.sorted().map { chord.spelledNote(for: $0, style: style).description }.joined(separator: ", "),
                  systemImage: "circle.dashed").foregroundStyle(Theme.second)
        } else if !state.bassMatches, let bass = chord.bass {
            Label("Lowest note: \(bass.description)", systemImage: "arrow.down.circle").foregroundStyle(Theme.second)
        } else {
            Label("Listening…", systemImage: "ear").foregroundStyle(Theme.textSecondary)
        }
    }
}
