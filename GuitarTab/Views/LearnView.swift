import SwiftUI
import GuitarKit

/// Learn mode: a random chord appears; play it and the app moves on once it hears it right.
/// The Basic ↔ Advanced slider sets the mix of chords.
struct LearnView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio
    @Environment(Favorites.self) private var favorites

    @State private var deck = LearnDeck(level: 0.15)
    @State private var chord: Chord?
    @State private var voicing: Voicing?
    @State private var generation = 0
    /// The listening target's own generation, to tell its "matched" apart from an old one.
    @State private var targetGeneration = -1
    @State private var revealed = false
    @State private var stats = LearnStats()
    @State private var celebrating = false
    /// The chord before this one, with the shape it was shown in.
    @State private var previous: (chord: Chord, voicing: Voicing?)?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Learn")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Play the chord shown. It moves on when it hears it right.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                InputBadge()
            }
            .padding(.top, 8)

            switch audio.status {
            case .denied:
                MicrophoneDeniedPanel()
            case let .failed(message):
                MessagePanel(symbol: "exclamationmark.triangle", title: "Input unavailable", detail: message)
            default:
                HStack(alignment: .top, spacing: 18) {
                    ChordCard(chord: chord, voicing: voicing, previous: previous, state: audio.targetState,
                              celebrating: celebrating, skip: skip, goBack: goBack)
                        .frame(maxWidth: .infinity)
                        .frame(height: 250)
                    LearnControls(stats: stats)
                        .frame(width: 360)
                        .frame(height: 250)
                }
                shape
                    .frame(maxWidth: .infinity)
                    .frame(height: 290)
                    .padding(18)
                    .glassPanel(cornerRadius: 22)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Theme.fifth, lineWidth: celebrating ? 3 : 0)
                            .shadow(color: Theme.fifth.opacity(celebrating ? 0.6 : 0), radius: 12))
                    .animation(.easeOut(duration: 0.25), value: celebrating)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .onAppear {
            audio.acquire()
            deck.level = settings.learnLevel
            deck.style = settings.accidentalStyle
            if chord == nil { advance() } else {
                targetGeneration = audio.setChordTarget(chord)
                if let voicing { audio.setChordShape(voicing) }
            }
        }
        .onDisappear {
            audio.setChordTarget(nil)
            audio.release()
        }
        .onChange(of: settings.learnLevel) { _, level in deck.level = level }
        .onChange(of: settings.tuningID) { _, _ in advance() }
        .onChange(of: audio.targetState.matched) { _, matched in
            guard matched, audio.targetState.generation == targetGeneration, !celebrating else { return }
            succeeded(after: audio.targetState.secondsToMatch)
        }
        .onKeyPress(.rightArrow) { skip(); return .handled }
        .onKeyPress(.leftArrow) { goBack(); return .handled }
        .focusable()
        .focusEffectDisabled()
    }

    @ViewBuilder private var shape: some View {
        if let chord, let voicing {
            if settings.learnShowShape || revealed {
                HStack(spacing: 18) {
                        FretboardView(
                            tuning: settings.tuning,
                            fretCount: settings.fretCount,
                            markers: ChordMarkers.markers(for: voicing, chord: chord, tuning: settings.tuning, style: settings.labelStyle),
                            barres: settings.labelStyle == .fingers ? voicing.barres.filter { $0.finger == 1 } : [],
                            mutedStrings: Set(voicing.frets.indices.filter { voicing.frets[$0] == nil }),
                            leftHanded: settings.leftHanded)
                        ChordDiagramView(voicing: voicing, chord: chord, tuning: settings.tuning,
                                         labelStyle: settings.labelStyle, leftHanded: settings.leftHanded,
                                         palette: settings.fretboardShade.palette)
                            .frame(width: 190, height: 250)
                }
                .transition(.opacity)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(Theme.accent)
                    Text("Shape hidden. Play it from memory.")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Button("Show this shape") { withAnimation { revealed = true } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Flow

    private func advance() {
        deck.level = settings.learnLevel
        deck.style = settings.accidentalStyle
        let next = deck.next(after: chord)
        if let chord { previous = (chord, voicing) }
        show(next, voicing: nil)
    }

    /// Back to the chord before; the one on screen becomes the "previous" one.
    private func goBack() {
        guard let back = previous else { return }
        previous = chord.map { ($0, voicing) }
        stats.streak = 0
        show(back.chord, voicing: back.voicing)
    }

    private func show(_ next: Chord, voicing shape: Voicing?) {
        celebrating = false
        revealed = false
        generation += 1
        let mine = generation
        chord = next
        voicing = shape
        targetGeneration = audio.setChordTarget(next)
        if let shape { audio.setChordShape(shape); return }
        let tuning = settings.tuning
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                VoicingGenerator.voicings(for: next, tuning: tuning)
            }.value
            guard mine == generation else { return }
            // Some chords have no playable shape in a tuning; pick another.
            guard !found.isEmpty else { chord = nil; advance(); return }
            let index = deck.voicingIndex(count: found.count)
            audio.setChordShape(found[index])
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { voicing = found[index] }
        }
    }

    private func skip() {
        stats.skipped += 1
        stats.streak = 0
        advance()
    }

    private func succeeded(after seconds: Double?) {
        stats.played += 1
        stats.streak += 1
        stats.best = max(stats.best, stats.streak)
        if let seconds { stats.times.append(seconds) }
        celebrating = true
        let mine = generation
        Task {
            try? await Task.sleep(for: .milliseconds(1100))
            guard mine == generation else { return }
            advance()
        }
    }
}

struct LearnStats {
    var played = 0
    var skipped = 0
    var streak = 0
    var best = 0
    var times: [Double] = []
    var averageTime: Double? { times.isEmpty ? nil : times.suffix(20).reduce(0, +) / Double(min(times.count, 20)) }
}

// MARK: Chord card

private struct ChordCard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Favorites.self) private var favorites
    let chord: Chord?
    let voicing: Voicing?
    let previous: (chord: Chord, voicing: Voicing?)?
    let state: ChordTargetTracker.State
    let celebrating: Bool
    let skip: () -> Void
    let goBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let chord {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(chord.prettySymbol)
                        .font(.system(size: 60, weight: .semibold))
                        .tracking(-1)
                        .foregroundStyle(celebrating ? Theme.fifth : Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .contentTransition(.numericText())
                    VStack(alignment: .leading, spacing: 6) {
                        Text(chord.displayName + (chord.inversionName.map { " · " + $0 } ?? ""))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        TierBadge(tier: chord.type.tier)
                    }
                    HeartButton(on: favorites.contains(chord, voicing)) { favorites.toggle(chord, voicing) }
                        .help("Favorite this chord and shape")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        Button(action: skip) {
                            Label("Skip", systemImage: "forward.end")
                                .frame(minWidth: 120)
                        }
                        .controlSize(.large)
                        .help("Skip this chord (→)")
                        if let previous {
                            HStack(spacing: 6) {
                                Button(action: goBack) {
                                    Label("Previous: " + previous.chord.prettySymbol, systemImage: "backward.end")
                                        .lineLimit(1)
                                }
                                .help("Go back to the chord before (←)")
                                HeartButton(on: favorites.contains(previous.chord, previous.voicing), size: 15) {
                                    favorites.toggle(previous.chord, previous.voicing)
                                }
                                .help("Favorite " + previous.chord.prettySymbol + " in the shape it was shown")
                            }
                        }
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: chord.symbol)

                HStack(spacing: 8) {
                    ForEach(Array(chord.notes.enumerated()), id: \.offset) { i, note in
                        NoteChip(name: note.description,
                                 step: chord.type.intervals[i].description,
                                 heard: state.heard.contains(note.pitchClass),
                                 missing: state.playing && state.missing.contains(note.pitchClass))
                    }
                    if let bass = chord.bass {
                        Text("Bass \(bass.description)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(state.bassMatches ? Theme.textSecondary : Theme.second)
                            .padding(.leading, 6)
                    }
                }

                feedback(chord)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .glassPanel(cornerRadius: 22)
    }

    @ViewBuilder private func feedback(_ chord: Chord) -> some View {
        let style = settings.accidentalStyle
        if celebrating {
            Label(state.secondsToMatch.map { String(format: "Nice! %.1f s", $0) } ?? "Nice!", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.fifth)
                .font(.system(size: 16, weight: .bold))
        } else if !state.playing {
            Label("Play it when you're ready", systemImage: "waveform")
                .foregroundStyle(Theme.textSecondary)
                .font(.system(size: 14, weight: .medium))
        } else if !state.extra.isEmpty {
            Label("Wrong note: " + state.extra.sorted().map { chord.spelledNote(for: $0, style: style).description }.joined(separator: ", "),
                  systemImage: "xmark.circle.fill")
                .foregroundStyle(Theme.third)
                .font(.system(size: 14, weight: .semibold))
        } else if !state.missing.isEmpty {
            Label("Missing: " + state.missing.sorted().map { chord.spelledNote(for: $0, style: style).description }.joined(separator: ", "),
                  systemImage: "circle.dashed")
                .foregroundStyle(Theme.second)
                .font(.system(size: 14, weight: .semibold))
        } else if !state.bassMatches, let bass = chord.bass {
            Label("Lowest note should be \(bass.description)", systemImage: "arrow.down.circle")
                .foregroundStyle(Theme.second)
                .font(.system(size: 14, weight: .semibold))
        } else {
            Label("Listening…", systemImage: "ear")
                .foregroundStyle(Theme.textSecondary)
                .font(.system(size: 14, weight: .medium))
        }
    }
}

struct HeartButton: View {
    let on: Bool
    var size: CGFloat = 20
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(on ? Theme.third : Theme.textTertiary)
                .frame(width: size + 12, height: size + 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct NoteChip: View {
    let name: String
    let step: String
    let heard: Bool
    let missing: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text(name).font(.system(size: 15, weight: .bold))
            Text(step).font(.system(size: 10, weight: .semibold)).opacity(0.75)
        }
        .foregroundStyle(heard ? Theme.onAccent : Theme.textPrimary)
        .frame(minWidth: 46, minHeight: 44)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(heard ? Theme.fifth : Theme.control))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(missing ? Theme.second : Theme.panelStroke, lineWidth: missing ? 2 : 1))
        .animation(.easeOut(duration: 0.12), value: heard)
        .animation(.easeOut(duration: 0.12), value: missing)
    }
}

// MARK: Controls

private struct LearnControls: View {
    @Environment(AppSettings.self) private var settings
    let stats: LearnStats

    private var mixLabel: String {
        switch settings.learnLevel {
        case ..<0.15: return "Basic chords"
        case ..<0.4: return "Mostly basic, some color"
        case ..<0.65: return "A mix of everything"
        case ..<0.85: return "Mostly advanced"
        default: return "Advanced and unusual, with inversions"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Chord mix").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(mixLabel).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 8) {
                    Text("Basic").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    Slider(value: Bindable(settings).learnLevel, in: 0...1)
                    Text("Advanced").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                }
            }
            Toggle("Show the shape", isOn: Bindable(settings).learnShowShape)
                .toggleStyle(.switch)
                .help("Turn off to test yourself on the chord name alone")
            Divider()
            HStack(spacing: 0) {
                StatTile(value: "\(stats.streak)", label: "Streak", accent: stats.streak >= 5)
                StatTile(value: "\(stats.best)", label: "Best")
                StatTile(value: "\(stats.played)", label: "Played")
                StatTile(value: stats.averageTime.map { String(format: "%.1fs", $0) } ?? "–", label: "Avg time")
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassPanel(cornerRadius: 22)
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    var accent = false

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .bold).monospacedDigit())
                .foregroundStyle(accent ? Theme.fifth : Theme.textPrimary)
                .contentTransition(.numericText())
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }
}
