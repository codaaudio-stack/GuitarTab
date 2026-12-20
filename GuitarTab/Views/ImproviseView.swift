import SwiftUI
import GuitarKit

/// Improvise mode: play any chord and it suggests eight musical next chords, four basic moves
/// inside the key and four advanced or unusual ones. Built from the same parts as Learn.
struct ImproviseView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio
    @Environment(Favorites.self) private var favorites

    /// Kept outside the view, so leaving Improvise and coming back resumes where you were.
    @Environment(ImproviseSession.self) private var session
    @State private var confirmFresh = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Improvise")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Play any chord. It suggests where to go next: 4 basic moves and 4 adventurous ones.")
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
                    PlayedCard(session: session, goBack: goBack, moreIdeas: moreIdeas)
                        .frame(maxWidth: .infinity)
                    ImproviseControls(session: session) { confirmFresh = true }
                        .frame(width: 360)
                }
                .frame(height: 206)
                SuggestionsPanel(session: session, select: select)
                shapePanel
                    .frame(maxWidth: .infinity, minHeight: 180, maxHeight: 290)
                    .padding(18)
                    .glassPanel(cornerRadius: 22)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .onAppear {
            audio.acquire()
            audio.followChords(true)
            // Anything the follower counted before now is old news.
            session.seenSequence = audio.followState.sequence
            if let shown = session.shownChord, session.voicings[shown.id] == nil { loadVoicings(for: shown) }
        }
        .onDisappear {
            audio.followChords(false)
            audio.release()
        }
        .onChange(of: audio.followState.sequence) { _, sequence in
            guard sequence != session.seenSequence else { return }
            session.seenSequence = sequence
            if let chord = audio.followState.chord { heard(chord) }
        }
        .onChange(of: settings.tuningID) { _, _ in
            session.voicings = [:]
            if let shown = session.shownChord { loadVoicings(for: shown) }
        }
        .alert("Start fresh?", isPresented: $confirmFresh) {
            Button("Start fresh", role: .destructive) { session.startFresh() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears the chords you've played, the suggestions and this session's counts. Your best follow streak is kept.")
        }
        .onKeyPress(.leftArrow) { goBack(); return .handled }
        .onKeyPress(.rightArrow) { moreIdeas(); return .handled }
        .focusable()
        .focusEffectDisabled()
    }

    // MARK: Shape

    @ViewBuilder private var shapePanel: some View {
        if let chord = session.shownChord {
            if let voicing = session.shownVoicing {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text(session.selected == nil ? "You played" : "Try next")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.5)
                            .textCase(.uppercase)
                            .foregroundStyle(Theme.textTertiary)
                        Text(chord.prettySymbol)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(chord.displayName)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        HeartButton(on: favorites.contains(chord, voicing), size: 15) { favorites.toggle(chord, voicing) }
                            .help("Favorite this chord and shape")
                        Spacer()
                        if let options = session.voicings[chord.id], options.count > 1 {
                            ShapeStepper(count: options.count, index: session.voicingIndex[chord.id] ?? 0) { i in
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                    session.voicingIndex[chord.id] = i
                                    session.handFret = options[i].baseFret
                                }
                            }
                        }
                    }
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
                            .frame(width: 170)
                    }
                }
                .transition(.opacity)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "guitars")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Theme.accent)
                Text("Strum a chord to get going")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Click a suggestion to see its shape here.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Flow

    private func heard(_ raw: Chord) {
        let followed = session.suggestions.contains { $0.chord.sameSound(as: raw) }
        session.record(raw, followed: followed)
        if let shown = session.shownChord { loadVoicings(for: shown) }
        for s in session.suggestions where session.voicings[s.chord.id] == nil { loadVoicings(for: s.chord) }
    }

    private func select(_ suggestion: ChordSuggestion) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            session.selected = session.selected == suggestion.id ? nil : suggestion.id
        }
        if let shown = session.shownChord, session.voicings[shown.id] == nil { loadVoicings(for: shown) }
    }

    private func goBack() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { session.undo() }
    }

    private func moreIdeas() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { session.moreIdeas() }
        for s in session.suggestions where session.voicings[s.chord.id] == nil { loadVoicings(for: s.chord) }
    }

    /// Finds the chord's shapes off the main thread and picks the one nearest the hand.
    private func loadVoicings(for chord: Chord) {
        guard session.loading.insert(chord.id).inserted else { return }
        let tuning = settings.tuning
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                VoicingGenerator.voicings(for: chord, tuning: tuning)
            }.value
            session.loading.remove(chord.id)
            session.voicings[chord.id] = found
            if session.voicingIndex[chord.id] == nil {
                session.voicingIndex[chord.id] = ImproviseSession.nearest(found, to: session.handFret)
            }
        }
    }
}

private extension Chord {
    /// The same chord whatever its spelling (C♯ or D♭).
    func sameSound(as other: Chord) -> Bool {
        root.pitchClass == other.root.pitchClass && type.id == other.type.id && bassPitch == other.bassPitch
    }
}

// MARK: Session

/// Everything about the Improvise session that should survive leaving the page.
@MainActor
@Observable
final class ImproviseSession {
    /// Chords played, oldest first, spelled in the key.
    var history: [Chord] = []
    var key: MusicalKey?
    var basic: [ChordSuggestion] = []
    var advanced: [ChordSuggestion] = []
    var suggestions: [ChordSuggestion] { basic + advanced }
    /// Which ideas come up; More ideas turns it.
    var variation = 0
    /// Hold: keep these eight suggestions while you try them, whatever you play.
    var holding = false
    /// The suggestion shown on the fretboard (nil: the chord just played).
    var selected: String?
    /// The suggestion that was just played, lit up for a moment.
    var justFollowed: String?
    var celebrating = false
    var stats = ImproviseStats()
    /// Last follower count this page has acted on.
    @ObservationIgnored var seenSequence = 0

    /// Shapes for each chord and which one is shown.
    var voicings: [String: [Voicing]] = [:]
    var voicingIndex: [String: Int] = [:]
    @ObservationIgnored var loading = Set<String>()
    /// Where the hand is on the neck: shapes for new chords are picked near here.
    var handFret = 0

    /// Longest run of suggestions followed, ever.
    private(set) var personalBest: Int
    @ObservationIgnored private let defaults: UserDefaults
    private static let bestKey = "improvisePersonalBest"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        personalBest = defaults.integer(forKey: Self.bestKey)
    }

    var current: Chord? { history.last }
    var previous: Chord? { history.count >= 2 ? history[history.count - 2] : nil }

    var shownChord: Chord? {
        if let selected, let s = suggestions.first(where: { $0.id == selected }) { return s.chord }
        return current
    }

    var shownVoicing: Voicing? {
        guard let chord = shownChord, let options = voicings[chord.id], !options.isEmpty else { return nil }
        return options[min(voicingIndex[chord.id] ?? 0, options.count - 1)]
    }

    func record(_ raw: Chord, followed: Bool) {
        let style = key?.style ?? .sharps
        var chord = Chord(root: raw.root.pitchClass, type: raw.type, style: style)
        if raw.bassPitch != raw.root.pitchClass { chord = chord.withBass(raw.bassPitch, style: style) }
        // The hand is now where this chord's shown shape was, if it was on screen.
        if let options = voicings[chord.id], let i = voicingIndex[chord.id], options.indices.contains(i) {
            handFret = options[i].baseFret
        }
        history.append(chord)
        if history.count > 24 { history.removeFirst(history.count - 24) }
        stats.played += 1
        if !suggestions.isEmpty {
            if followed {
                stats.followed += 1
                stats.streak += 1
                if stats.streak > personalBest {
                    personalBest = stats.streak
                    defaults.set(personalBest, forKey: Self.bestKey)
                }
                justFollowed = suggestions.first { $0.chord.sameSound(as: chord) }?.id
                celebrating = true
                let mark = stats.played
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1200))
                    if self.stats.played == mark { self.celebrating = false; self.justFollowed = nil }
                }
            } else {
                stats.streak = 0
            }
        }
        if !holding || suggestions.isEmpty {
            selected = nil
            refresh()
        }
    }

    func refresh() {
        guard let chord = current else { key = nil; basic = []; advanced = []; return }
        let result = Improviser.suggest(after: chord, history: history, variation: variation)
        key = result.key
        basic = result.basic
        advanced = result.advanced
    }

    func moreIdeas() {
        guard current != nil else { return }
        variation += 1
        selected = nil
        refresh()
    }

    /// Drops the last chord, for when it was misheard or you changed your mind.
    func undo() {
        guard history.count >= 2 else { return }
        history.removeLast()
        selected = nil
        refresh()
    }

    func startFresh() {
        history = []
        variation = 0
        selected = nil
        justFollowed = nil
        celebrating = false
        stats = ImproviseStats()
        refresh()
    }

    /// The easiest shape near the hand: shapes are sorted easiest first, so distance up the
    /// neck is traded off against how far down the list a shape is.
    static func nearest(_ voicings: [Voicing], to fret: Int) -> Int {
        guard !voicings.isEmpty else { return 0 }
        let pool = voicings.prefix(12)
        return pool.indices.min { a, b in
            cost(pool[a], index: a, fret: fret) < cost(pool[b], index: b, fret: fret)
        } ?? 0
    }

    private static func cost(_ v: Voicing, index: Int, fret: Int) -> Double {
        Double(abs(v.baseFret - fret)) + 0.6 * Double(index)
    }
}

struct ImproviseStats {
    var played = 0
    var followed = 0
    var streak = 0
    var followRate: Int? { played > 1 ? Int((Double(followed) / Double(played - 1) * 100).rounded()) : nil }
}

// MARK: Played card

private struct PlayedCard: View {
    @Environment(Favorites.self) private var favorites
    @Bindable var session: ImproviseSession
    let goBack: () -> Void
    let moreIdeas: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if let chord = session.current {
                    Text(chord.prettySymbol)
                        .font(.system(size: 56, weight: .semibold))
                        .tracking(-1)
                        .foregroundStyle(session.celebrating ? Theme.fifth : Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .contentTransition(.numericText())
                    VStack(alignment: .leading, spacing: 6) {
                        Text(chord.displayName + (chord.inversionName.map { " · " + $0 } ?? ""))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        if let key = session.key {
                            Text("Sounds like \(key.description)")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        }
                    }
                    let voicing = session.voicings[chord.id].flatMap { list in
                        session.voicingIndex[chord.id].flatMap { list.indices.contains($0) ? list[$0] : nil }
                    }
                    HeartButton(on: favorites.contains(chord, voicing)) { favorites.toggle(chord, voicing) }
                        .help("Favorite this chord")
                } else {
                    Text("–")
                        .font(.system(size: 56, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    Text("Waiting for your first chord")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    let prevName = session.previous?.prettySymbol
                    Button(action: goBack) {
                        CardActionLabel(symbol: "backward.end", title: prevName ?? "Previous")
                    }
                    .buttonStyle(CardActionStyle())
                    .disabled(session.previous == nil)
                    .help(prevName.map { "Go back to \($0) and its ideas, dropping the last chord (←)" } ?? "Go back to the chord before (←)")
                    Button { session.holding.toggle() } label: {
                        CardActionLabel(symbol: session.holding ? "pin.fill" : "pin", title: session.holding ? "Holding" : "Hold")
                    }
                    .buttonStyle(CardActionStyle(on: session.holding))
                    .help("Keep these eight ideas on screen while you try them out")
                    Button(action: moreIdeas) {
                        CardActionLabel(symbol: "sparkles", title: "More ideas")
                    }
                    .buttonStyle(CardActionStyle())
                    .disabled(session.current == nil)
                    .help("Show different ideas for this chord (→)")
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: session.current?.id)

            HistoryStrip(history: session.history)

            feedback
            Spacer(minLength: 0)
        }
        .padding(22)
        .glassPanel(cornerRadius: 22)
    }

    @ViewBuilder private var feedback: some View {
        if session.celebrating {
            Label("Nice move! You followed a suggestion", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.fifth)
                .font(.system(size: 14, weight: .bold))
        } else if session.holding {
            Label("Holding these ideas. Play any of them.", systemImage: "pin")
                .foregroundStyle(Theme.accent)
                .font(.system(size: 14, weight: .semibold))
        } else {
            Label(session.current == nil ? "Strum any chord" : "Listening… play a suggestion or anything you like",
                  systemImage: "waveform")
                .foregroundStyle(Theme.textSecondary)
                .font(.system(size: 14, weight: .medium))
        }
    }
}

/// The last few chords played, oldest on the left.
private struct HistoryStrip: View {
    let history: [Chord]

    var body: some View {
        HStack(spacing: 6) {
            Text("PLAYED")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 52, alignment: .leading)
            if history.isEmpty {
                Text("Your chords will line up here")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textTertiary)
            }
            ViewThatFits(in: .horizontal) {
                chips(10)
                chips(7)
                chips(5)
                chips(3)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 28)
    }

    private func chips(_ n: Int) -> some View {
        let items = Array(history.suffix(n).enumerated())
        let total = items.count
        return HStack(spacing: 6) {
            ForEach(items, id: \.offset) { i, chord in
                let last = i == total - 1
                Text(chord.prettySymbol)
                    .font(.system(size: 12.5, weight: last ? .bold : .semibold))
                    .foregroundStyle(last ? Theme.onAccent : Theme.controlText)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(last ? Theme.accent : Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(last ? Color.clear : Theme.panelStroke, lineWidth: 1))
            }
        }
    }
}

// MARK: Suggestions

private struct SuggestionsPanel: View {
    @Bindable var session: ImproviseSession
    let select: (ChordSuggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Basic", note: "Inside the key", items: session.basic)
            row("Advanced", note: "Color, surprise", items: session.advanced)
        }
        .opacity(session.suggestions.isEmpty ? 0 : 1)
        .overlay {
            if session.suggestions.isEmpty {
                Label("Ideas appear here after your first chord", systemImage: "sparkles")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(18)
        .glassPanel(cornerRadius: 22)
    }

    private func row(_ title: String, note: String, items: [ChordSuggestion]) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(note).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary)
            }
            .frame(width: 104, alignment: .leading)
            .lineLimit(1)
            ForEach(0..<4, id: \.self) { i in
                if items.indices.contains(i) {
                    let s = items[i]
                    Button { select(s) } label: { SuggestionTile(suggestion: s, followed: session.justFollowed == s.id) }
                        .buttonStyle(SuggestionStyle(on: session.selected == s.id))
                        .help(s.reason.isEmpty ? s.chord.displayName : s.chord.displayName + ": " + s.reason)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.control.opacity(0.5))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.panelStroke, lineWidth: 1))
                        .frame(maxWidth: .infinity)
                        .frame(height: 58)
                }
            }
        }
    }
}

private struct SuggestionTile: View {
    let suggestion: ChordSuggestion
    let followed: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(suggestion.chord.prettySymbol)
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(suggestion.numeral)
                        .font(.system(size: 11, weight: .bold).monospaced())
                        .opacity(0.7)
                        .lineLimit(1)
                }
                Text(suggestion.reason)
                    .font(.system(size: 10.5, weight: .medium))
                    .opacity(0.7)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if followed {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.fifth)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 58)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Theme.fifth, lineWidth: followed ? 2 : 0))
        .animation(.easeOut(duration: 0.2), value: followed)
    }
}

/// The card's tile style, filling the row's width.
private struct SuggestionStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(on ? Theme.onAccent : Theme.controlText)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(on ? Theme.accent : (configuration.isPressed ? Theme.controlHover : Theme.control)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(on ? Color.clear : Theme.panelStroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: on)
    }
}

/// "Shape 2 of 9" with arrows, to try other shapes of the chord shown.
private struct ShapeStepper: View {
    let count: Int
    let index: Int
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button { choose(max(0, index - 1)) } label: { Image(systemName: "chevron.left").frame(width: 22, height: 22) }
                .disabled(index == 0)
            Text("Shape \(index + 1) of \(count)")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                .frame(minWidth: 86)
            Button { choose(min(count - 1, index + 1)) } label: { Image(systemName: "chevron.right").frame(width: 22, height: 22) }
                .disabled(index >= count - 1)
        }
        .buttonStyle(.borderless)
        .help("Other shapes for this chord. New chords are shown near where your hand is.")
    }
}

// MARK: Controls

private struct ImproviseControls: View {
    @Bindable var session: ImproviseSession
    let startFresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your session").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(session.key.map { "In \($0.description)" } ?? "Key: listening")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 8) {
                StatTile(value: "\(session.stats.streak)", label: "Follow streak",
                         note: "Best \(session.personalBest)", noteColor: Theme.fifth)
                    .help("Suggestions played in a row. Your longest ever is in green.")
                StatTile(value: "\(session.stats.played)", label: "Played",
                         note: session.history.isEmpty ? "–" : "\(Set(session.history.map(\.id)).count) different")
                StatTile(value: "\(session.stats.followed)", label: "Followed",
                         note: session.stats.followRate.map { "\($0)% of moves" } ?? "–")
                    .help("How many times you played one of the suggestions")
            }
            Button(action: startFresh) {
                Label("Start fresh", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
            }
            .buttonStyle(CardActionStyle())
            .help("Clear the chords played and this session's counts")
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassPanel(cornerRadius: 22)
    }
}
