import SwiftUI
import GuitarKit

/// Learn mode: a random chord appears; play it and the app moves on once it hears it right.
/// The Basic ↔ Advanced slider sets the mix of chords.
struct LearnView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio
    @Environment(Favorites.self) private var favorites

    /// Kept outside the view, so leaving Learn and coming back resumes where you were.
    @Environment(LearnSession.self) private var session
    @State private var confirmFresh = false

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
            }
            .padding(.top, 8)

            switch audio.status {
            case .denied:
                MicrophoneDeniedPanel()
            case let .failed(message):
                MessagePanel(symbol: "exclamationmark.triangle", title: "Input unavailable", detail: message)
            default:
                HStack(alignment: .top, spacing: 18) {
                    ChordCard(chord: session.chord, voicing: session.voicing, previous: session.previous, state: audio.targetState,
                              celebrating: session.celebrating, leveledUp: session.leveledUp,
                              holding: Bindable(session).holding,
                              skip: skip, goBack: goBack)
                        .frame(maxWidth: .infinity)
                        .frame(height: 250)
                    LearnControls(stats: session.stats, personalBest: session.personalBest) { confirmFresh = true }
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
                            .strokeBorder(Theme.fifth, lineWidth: session.celebrating ? 3 : 0)
                            .shadow(color: Theme.fifth.opacity(session.celebrating ? 0.6 : 0), radius: 12))
                    .animation(.easeOut(duration: 0.25), value: session.celebrating)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .onAppear {
            audio.acquire()
            session.deck.level = settings.learnLevel
            session.deck.style = settings.accidentalStyle
            if session.chord == nil { advance() } else { resume() }
        }
        .onDisappear {
            audio.clearChordTarget(ifGeneration: session.targetGeneration)
            audio.release()
        }
        .onChange(of: settings.learnLevel) { _, level in session.deck.level = level }
        .onChange(of: settings.tuningID) { _, _ in advance() }
        .onChange(of: audio.targetState.matched) { _, matched in
            guard matched, audio.targetState.generation == session.targetGeneration, !session.celebrating else { return }
            succeeded(after: audio.targetState.secondsToMatch)
        }
        .alert("Start fresh?", isPresented: $confirmFresh) {
            Button("Start fresh", role: .destructive) { startFresh() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This resets your streak, chords played and average time, and deals a new chord. Your personal best is kept.")
        }
        .onKeyPress(.rightArrow) { skip(); return .handled }
        .onKeyPress(.leftArrow) { goBack(); return .handled }
        .focusable()
        .focusEffectDisabled()
    }

    @ViewBuilder private var shape: some View {
        if let chord = session.chord, let voicing = session.voicing {
            if settings.learnShowShape || session.revealed {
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
                    Button("Show this shape") { withAnimation { session.revealed = true } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Flow

    private func advance() {
        session.deck.level = settings.learnLevel
        session.deck.style = settings.accidentalStyle
        let next = session.deck.next(after: session.chord)
        if let chord = session.chord { session.previous = (chord, session.voicing) }
        show(next, voicing: nil)
    }

    /// Back to the chord before; the one on screen becomes the "previous" one.
    private func goBack() {
        guard let back = session.previous else { return }
        session.previous = session.chord.map { ($0, session.voicing) }
        session.stats.streak = 0
        show(back.chord, voicing: back.voicing)
    }

    private func show(_ next: Chord, voicing shape: Voicing?) {
        session.celebrating = false
        session.leveledUp = false
        session.revealed = false
        session.generation += 1
        let mine = session.generation
        session.chord = next
        session.voicing = shape
        session.targetGeneration = audio.setChordTarget(next)
        if shape != nil { audio.setChordShape(shape); return }
        let tuning = settings.tuning
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                VoicingGenerator.voicings(for: next, tuning: tuning)
            }.value
            guard mine == session.generation else { return }
            // Some chords have no playable shape in a tuning; pick another.
            guard !found.isEmpty else { session.chord = nil; advance(); return }
            let index = session.deck.voicingIndex(for: found)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { session.voicing = found[index] }
            audio.setChordShape(found[index])
        }
    }

    /// Back on the Learn page: the same chord, listening again.
    private func resume() {
        guard let chord = session.chord else { return }
        session.celebrating = false
        session.targetGeneration = audio.setChordTarget(chord)
        if let voicing = session.voicing { audio.setChordShape(voicing) }
    }

    /// Clears this session's counts and deals a new chord. The personal best stays.
    private func startFresh() {
        if let start = session.levelUpStart {
            withAnimation { settings.learnLevel = start }
            session.levelUpStart = nil
        }
        session.stats = LearnStats()
        session.previous = nil
        session.chord = nil
        advance()
    }

    private func skip() {
        session.stats.skipped += 1
        session.stats.streak = 0
        advance()
    }

    private func succeeded(after seconds: Double?) {
        session.stats.played += 1
        if let seconds { session.stats.times.append(seconds) }
        session.celebrating = true
        let mine = session.generation
        if session.holding {
            // Practising one chord over and over: no streak, just play it again.
            Task {
                try? await Task.sleep(for: .milliseconds(1100))
                guard mine == session.generation, session.holding else {
                    if mine == session.generation { advance() }
                    return
                }
                resume()
            }
            return
        }
        session.stats.streak += 1
        session.stats.best = max(session.stats.best, session.stats.streak)
        session.recordStreak()
        if settings.learnLevelUp, session.stats.streak % 10 == 0, settings.learnLevel < 1 {
            if session.levelUpStart == nil { session.levelUpStart = settings.learnLevel }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
                settings.learnLevel = min(1, settings.learnLevel + 0.05)
            }
            session.leveledUp = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(1100))
            guard mine == session.generation else { return }
            advance()
        }
    }
}

/// Everything about the Learn session that should survive leaving the page: the chord on
/// screen, the deck, the counts and the personal best (saved between launches).
@MainActor
@Observable
final class LearnSession {
    var deck = LearnDeck(level: 0.15)
    var chord: Chord?
    var voicing: Voicing?
    var generation = 0
    /// The listening target's own generation, to tell its "matched" apart from an old one.
    var targetGeneration = -1
    var revealed = false
    var stats = LearnStats()
    var celebrating = false
    /// Hold: stay on this chord after playing it right, to practise it again and again.
    var holding = false
    /// Where the mix slider was before Level Up first moved it; Start fresh goes back there.
    var levelUpStart: Double?
    /// Shown with the celebration after a Level Up step.
    var leveledUp = false
    /// The chord before this one, with the shape it was shown in.
    var previous: (chord: Chord, voicing: Voicing?)?
    /// Longest streak ever.
    private(set) var personalBest: Int

    @ObservationIgnored private let defaults: UserDefaults
    private static let bestKey = "learnPersonalBest"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        personalBest = defaults.integer(forKey: Self.bestKey)
    }

    func recordStreak() {
        guard stats.streak > personalBest else { return }
        personalBest = stats.streak
        defaults.set(personalBest, forKey: Self.bestKey)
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
    let leveledUp: Bool
    @Binding var holding: Bool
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
                    HStack(spacing: 8) {
                        let prevName = previous?.chord.prettySymbol
                        let prevLoved = previous.map { favorites.contains($0.chord, $0.voicing) } ?? false
                        Button {
                            if let previous { favorites.toggle(previous.chord, previous.voicing) }
                        } label: {
                            CardActionLabel(symbol: prevLoved ? "heart.fill" : "heart", title: "Favorite",
                                            tint: prevLoved ? Theme.third : nil)
                        }
                        .buttonStyle(CardActionStyle())
                        .disabled(previous == nil)
                        .help(prevName.map { "Favorite \($0) in the shape it was shown" } ?? "Favorite the previous chord")
                        Button(action: goBack) {
                            CardActionLabel(symbol: "backward.end", title: prevName ?? "Previous")
                        }
                        .buttonStyle(CardActionStyle())
                        .disabled(previous == nil)
                        .help(prevName.map { "Go back to \($0) (←)" } ?? "Go back to the chord before (←)")
                        Button { holding.toggle() } label: {
                            CardActionLabel(symbol: holding ? "pin.fill" : "pin", title: holding ? "Holding" : "Hold")
                        }
                        .buttonStyle(CardActionStyle(on: holding))
                        .help("Stay on this chord to practise it again and again. Reps on hold don't add to your streak.")
                        Button(action: skip) {
                            CardActionLabel(symbol: "forward.end", title: "Skip")
                        }
                        .buttonStyle(CardActionStyle())
                        .help("Skip this chord (→)")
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
            HStack(spacing: 14) {
                Label(state.secondsToMatch.map { String(format: "Nice! %.1f s", $0) } ?? "Nice!", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.fifth)
                if leveledUp {
                    Label("Level up!", systemImage: "arrow.up.circle.fill")
                        .foregroundStyle(Theme.accent)
                        .transition(.scale.combined(with: .opacity))
                }
            }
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

/// Icon over a short title, centered, for the Learn card's row of actions.
struct CardActionLabel: View {
    let symbol: String
    let title: String
    var tint: Color? = nil

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.foreground))
                .frame(height: 18)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: 64, height: 52)
    }
}

/// The same rounded tile for every action on the Learn card; lit when on.
struct CardActionStyle: ButtonStyle {
    var on = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(on ? Theme.onAccent : Theme.controlText)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(on ? Theme.accent : (configuration.isPressed ? Theme.controlHover : Theme.control)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(on ? Color.clear : Theme.panelStroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: on)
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

struct NoteChip: View {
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
    let personalBest: Int
    let startFresh: () -> Void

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
        VStack(alignment: .leading, spacing: 12) {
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
            HStack(spacing: 0) {
                Toggle("Show the shape", isOn: Bindable(settings).learnShowShape)
                    .help("Turn off to test yourself on the chord name alone")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle("Level Up Mode", isOn: Bindable(settings).learnLevelUp)
                    .help("Every 10 in a row moves the chord mix a step toward Advanced")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 12.5, weight: .medium))
            HStack(spacing: 8) {
                StatTile(value: "\(stats.streak)", label: "Streak",
                         note: "Best \(personalBest)", noteColor: Theme.fifth)
                    .help("Your longest streak ever is in green")
                StatTile(value: "\(stats.played)", label: "Played", note: "\(stats.skipped) skipped")
                StatTile(value: stats.averageTime.map { String(format: "%.1fs", $0) } ?? "–", label: "Avg time",
                         note: "last 20")
            }
            Button(action: startFresh) {
                Label("Start fresh", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
            }
            .buttonStyle(CardActionStyle())
            .help("Reset this session's streak and counts and deal a new chord")
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassPanel(cornerRadius: 22)
    }
}

/// One stat: value, label and a small note, in the same rounded tile as the card's buttons.
private struct StatTile: View {
    let value: String
    let label: String
    let note: String
    var noteColor: Color = Theme.textTertiary

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textTertiary)
            Text(note)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(noteColor)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.control))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.panelStroke, lineWidth: 1))
    }
}
