import SwiftUI
import GuitarKit

/// Scale mode: pick any scale and a fret range, play its notes in any order and watch them
/// light up. When the range is done it repeats, or moves along the neck.
struct ScaleView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio

    /// Kept outside the view, so leaving Scales and coming back resumes where you were.
    @Environment(ScaleSession.self) private var session
    @State private var confirmFresh = false

    private var scale: Scale {
        Scale.readable(root: PitchClass(settings.scaleRoot), type: .named(settings.scaleTypeID), style: settings.accidentalStyle)
    }

    /// Everything that changes which notes to play.
    private var targetKey: String {
        "\(scale.id)|\(session.walker.range)|\(settings.tuningID)|\(settings.scaleRuns)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Scales")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(settings.scaleRuns == 1 ? "Play every note in the range, in any order. Each one lights up when it hears it."
                         : "Follow the tab from the low strings to the high ones and back. Each note lights up when it hears it.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                MetronomeBar(metronome: session.metronome, shortcuts: !session.choosing)
            }
            .padding(.top, 8)

            switch audio.status {
            case .denied:
                MicrophoneDeniedPanel()
            case let .failed(message):
                MessagePanel(symbol: "exclamationmark.triangle", title: "Input unavailable", detail: message)
            default:
                ScalePickerBar(scale: scale, session: session)
                HStack(alignment: .top, spacing: 18) {
                    ScaleCard(scale: scale, session: session, state: audio.scaleState,
                              move: move, restart: listen, hear: hear)
                        .frame(maxWidth: .infinity)
                    ScaleControls(session: session) { confirmFresh = true }
                        .frame(width: 360)
                }
                .frame(height: 224)
                fretboard
                ScaleTabStrip(runs: Scale.runs(of: session.path, count: settings.scaleRuns), tuning: settings.tuning,
                              state: audio.scaleState, hearing: session.hearingIndex)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glassPanel(cornerRadius: 22)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .onAppear {
            audio.acquire()
            session.restore(from: settings)
            listen()
            if AudioMonitor.demoScale { playDemo() }
        }
        .onDisappear {
            session.demoTask?.cancel()
            session.choosing = false
            session.stopHearing()
            session.metronome.stop()
            session.celebrating = false
            session.targetGeneration = audio.setScaleTarget(pitches: [], scale: [])
            audio.release()
        }
        .onChange(of: targetKey) { _, _ in listen() }
        .onChange(of: session.walker.range) { _, range in
            settings.scaleLowFret = range.lowerBound
            settings.scaleHighFret = range.upperBound
        }
        .onChange(of: settings.scaleOrder) { _, order in session.walker.order = order }
        .onChange(of: settings.fretCount) { _, count in session.walker.setLastFret(count) }
        .onChange(of: audio.scaleState.complete) { _, complete in
            guard complete, audio.scaleState.generation == session.targetGeneration, !session.celebrating else { return }
            finished()
        }
        .alert("Start fresh?", isPresented: $confirmFresh) {
            Button("Start fresh", role: .destructive) { session.stats = ScaleStats(); listen() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This resets your clean streak, ranges completed and times. Your best streak is kept.")
        }
    }

    // MARK: Fretboard

    private var fretboard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text("Frets \(session.walker.range.lowerBound)–\(session.walker.range.upperBound)")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                Text("Drag the ends of the blue bar to resize it, or the middle to slide it.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Picker("Times through", selection: Bindable(settings).scaleRuns) {
                    Text("Low to high").tag(1)
                    Text("There and back").tag(2)
                    Text("There and back twice").tag(4)
                }
                .pickerStyle(.menu)
                .frame(width: 170)
                .help("How many times the tab runs through the range before it's done")
                Picker("Notes shown", selection: Bindable(settings).scaleShowsAll) {
                    Text("One path").tag(false)
                    Text("All positions").tag(true)
                }
                .frame(width: 190)
                .help("One path shows each note once, as in the tab. All positions shows every place it can be played.")
                Picker("Labels", selection: Bindable(settings).scaleShowsIntervals) {
                    Text("Notes").tag(false)
                    Text("Intervals").tag(true)
                }
                .frame(width: 150)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            FretboardView(tuning: settings.tuning, fretCount: settings.fretCount, markers: markers,
                          leftHanded: settings.leftHanded, highlightRange: session.walker.range, showFretNumbers: false)
                .overlay {
                    FretRangeSelector(range: session.walker.range, tuning: settings.tuning, fretCount: settings.fretCount,
                                      leftHanded: settings.leftHanded) { session.walker.place($0) }
                }
        }
        .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 340)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .glassPanel(cornerRadius: 22)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.fifth, lineWidth: session.celebrating ? 3 : 0)
                .shadow(color: Theme.fifth.opacity(session.celebrating ? 0.6 : 0), radius: 12)
                .allowsHitTesting(false))
        .animation(.easeOut(duration: 0.25), value: session.celebrating)
    }

    private var markers: [FretMarker] {
        let scale = scale, tuning = settings.tuning, state = audio.scaleState
        let shown = settings.scaleShowsAll ? scale.positions(in: session.walker.range, tuning: tuning) : session.path
        return shown.compactMap { p in
            let midi = tuning.midiNote(string: p.string, fret: p.fret)
            guard let step = scale.step(of: PitchClass(midi)) else { return nil }
            let status: FretMarker.Status = midi == (session.hearing ?? state.current) ? .glowing
                : (state.played.contains(midi) ? .played : .idle)
            return FretMarker(string: p.string, fret: p.fret,
                              label: settings.scaleShowsIntervals ? step.description : scale.root.adding(step).pretty,
                              degree: step.degree, isOpen: p.fret == 0, state: status)
        }
    }

    // MARK: Flow

    /// Listens for the scale in the range on screen, from the beginning.
    private func listen() {
        session.stopHearing()
        session.celebrating = false
        let tuning = settings.tuning
        session.path = scale.path(in: session.walker.range, tuning: tuning)
        session.targetGeneration = audio.setScaleTarget(
            pitches: Set(session.path.map { tuning.midiNote(string: $0.string, fret: $0.fret) }),
            scale: scale.pitchClasses, runs: settings.scaleRuns)
    }

    private func move(up: Bool) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { session.walker.move(up: up) }
    }

    private func finished() {
        session.record(seconds: audio.scaleState.seconds, clean: audio.scaleState.mistakes == 0)
        session.celebrating = true
        let mine = session.targetGeneration
        Task {
            try? await Task.sleep(for: .milliseconds(1100))
            guard mine == session.targetGeneration else { return }
            let before = session.walker.range
            if settings.scaleMovesOn {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { session.walker.advance() }
            }
            // A new range starts listening through `targetKey`.
            if session.walker.range == before { listen() }
        }
    }

    /// Plays the path as sound, lighting each note, then listens again.
    private func hear() {
        if session.hearingTask != nil { listen(); return }
        listen()
        // The playback has its own pace; a beat under it would only clash.
        session.metronome.stop()
        session.targetGeneration = audio.setScaleTarget(pitches: [], scale: [])
        let tuning = settings.tuning
        // Twice is only the same again.
        let notes = Scale.runs(of: session.path, count: min(settings.scaleRuns, 2)).joined()
            .map { tuning.midiNote(string: $0.string, fret: $0.fret) }
        let device = audio.preferredOutput()?.id, route = audio.outputRoute, a4 = settings.a4Reference
        let spacing = 0.32
        session.playbackError = nil
        session.hearingTask = Task {
            do {
                try await session.player.play(notes, spacing: spacing, a4: a4, device: device, route: route)
                let clock = ContinuousClock(), start = clock.now
                for (i, note) in notes.enumerated() {
                    session.hearing = note
                    session.hearingIndex = i
                    try await clock.sleep(until: start + .seconds(spacing * Double(i + 1)))
                }
                session.hearing = nil
                session.hearingIndex = nil
                try await Task.sleep(for: .milliseconds(700))
            } catch is CancellationError {
                return
            } catch {
                session.playbackError = error.localizedDescription
            }
            listen()
        }
    }

    /// Testing aid (`--demo-scale`): plays the scale into the checker, range after range.
    private func playDemo() {
        session.demoTask?.cancel()
        session.demoTask = Task {
            // Later than any earlier demo, and silent first, so its last note isn't taken as still ringing.
            var time = ProcessInfo.processInfo.systemUptime
            audio.scaleTracker.process(note: nil, level: 0, time: time)
            time += 0.2
            audio.scaleTracker.process(note: nil, level: 0, time: time)
            while !Task.isCancelled, session.targetGeneration == audio.scaleState.generation || session.celebrating {
                let tuning = settings.tuning
                let state = audio.scaleState
                let path = state.run % 2 == 0 ? session.path : session.path.reversed()
                let next = path.map { tuning.midiNote(string: $0.string, fret: $0.fret) }.first { !state.played.contains($0) }
                for _ in 0..<10 {
                    audio.scaleTracker.process(note: session.celebrating ? nil : next, level: 0.1, time: time)
                    time += 0.02
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}

// MARK: Session

/// Everything about the Scales session that should survive leaving the page.
@MainActor
@Observable
final class ScaleSession {
    var walker = RangeWalker(range: 5...8, order: .downThenUp, lastFret: 17)
    /// The notes to play, lowest to highest, each pitch once.
    var path: [FretPosition] = []
    var targetGeneration = -1
    var celebrating = false
    /// The scale list is open. The arrow keys belong to its search field then.
    var choosing = false
    var stats = ScaleStats()
    /// Most ranges in a row without a wrong note, ever.
    private(set) var personalBest: Int

    /// The note being played back as sound.
    var hearing: Int?
    /// Its place in the tab.
    var hearingIndex: Int?
    var hearingTask: Task<Void, Never>?
    var playbackError: String?
    @ObservationIgnored let player = ScalePlayer()
    @ObservationIgnored let metronome = Metronome()
    @ObservationIgnored var demoTask: Task<Void, Never>?
    @ObservationIgnored private var restored = false

    @ObservationIgnored private let defaults: UserDefaults
    private static let bestKey = "scalePersonalBest"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        personalBest = defaults.integer(forKey: Self.bestKey)
    }

    /// The first time the page shows, picks up the range saved last time. After that it only
    /// follows settings changed while the page was away.
    func restore(from settings: AppSettings) {
        if !restored {
            restored = true
            let low = settings.scaleLowFret
            walker = RangeWalker(range: low...max(low, settings.scaleHighFret), order: settings.scaleOrder, lastFret: settings.fretCount)
        }
        walker.setLastFret(settings.fretCount)
    }

    func record(seconds: Double?, clean: Bool) {
        stats.completed += 1
        stats.lastTime = seconds
        stats.streak = clean ? stats.streak + 1 : 0
        if clean { stats.clean += 1 }
        if stats.streak > personalBest {
            personalBest = stats.streak
            // The demo's streak isn't the player's.
            if !AudioMonitor.demoScale { defaults.set(personalBest, forKey: Self.bestKey) }
        }
    }

    func stopHearing() {
        hearingTask?.cancel()
        hearingTask = nil
        hearing = nil
        hearingIndex = nil
        player.stop()
    }
}

struct ScaleStats {
    var completed = 0
    /// Ranges completed without a wrong note.
    var clean = 0
    var streak = 0
    var lastTime: Double?
}

// MARK: Choosing the scale

/// The root, and a button that opens every scale.
private struct ScalePickerBar: View {
    @Environment(AppSettings.self) private var settings
    let scale: Scale
    @Bindable var session: ScaleSession
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PitchClass.all, id: \.self) { pc in
                Chip(title: Scale.readable(root: pc, type: scale.type, style: settings.accidentalStyle).root.pretty,
                     isSelected: pc.value == settings.scaleRoot, namespace: highlight, highlightID: "scaleRoot", minWidth: 46) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { settings.scaleRoot = pc.value }
                }
            }
            Spacer(minLength: 12)
            Button { session.choosing.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "music.note.list").foregroundStyle(Theme.accent)
                    Text(scale.type.name).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textTertiary)
                }
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 12)
                .frame(width: 260, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.control))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.panelStroke, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Choose from all \(ScaleType.all.count) scales")
            .popover(isPresented: $session.choosing, arrowEdge: .bottom) {
                ScaleList { session.choosing = false }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassPanel(cornerRadius: 16)
    }
}

/// Every scale by family, with search and the hearted ones on top.
private struct ScaleList: View {
    @Environment(AppSettings.self) private var settings
    let done: () -> Void
    @State private var search = ""

    private func matches(_ type: ScaleType) -> Bool {
        search.isEmpty || ([type.name, type.family.rawValue] + type.aliases).contains { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        let favorites = settings.scaleFavorites.compactMap { ScaleType.byID[$0] }.filter(matches)
        let families = ScaleFamily.allCases.map { f in (f, ScaleType.all.filter { $0.family == f && matches($0) }) }
            .filter { !$0.1.isEmpty }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textTertiary)
                TextField("Search \(ScaleType.all.count) scales", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
            }
            .padding(14)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !favorites.isEmpty {
                        section("Favorites", favorites)
                    }
                    ForEach(families, id: \.0) { family, types in
                        section(family.rawValue, types)
                    }
                    if families.isEmpty {
                        Text("No scale by that name")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(30)
                    }
                }
                .padding(10)
            }
        }
        .frame(width: 440, height: 480)
    }

    @ViewBuilder private func section(_ title: String, _ types: [ScaleType]) -> some View {
        Text(title.uppercased())
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 10)
            .padding(.top, 10)
        ForEach(types) { type in
            let on = type.id == settings.scaleTypeID
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { settings.scaleTypeID = type.id }
                    done()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(type.name).font(.system(size: 13, weight: .semibold))
                            if !type.aliases.isEmpty {
                                Text(type.aliases.joined(separator: ", ")).font(.system(size: 10.5)).opacity(0.7)
                            }
                        }
                        Spacer()
                        Text(type.formula).font(.system(size: 11).monospacedDigit()).opacity(0.7)
                    }
                    .lineLimit(1)
                    .foregroundStyle(on ? Theme.onAccent : Theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Theme.accent : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HeartButton(on: settings.scaleFavorites.contains(type.id), size: 13) { settings.toggleFavorite(type) }
            }
        }
    }
}

private extension AppSettings {
    func toggleFavorite(_ type: ScaleType) {
        if let i = scaleFavorites.firstIndex(of: type.id) { scaleFavorites.remove(at: i) } else { scaleFavorites.insert(type.id, at: 0) }
    }
}

// MARK: Scale card

private struct ScaleCard: View {
    @Environment(AppSettings.self) private var settings
    let scale: Scale
    let session: ScaleSession
    let state: ScaleTracker.State
    let move: (Bool) -> Void
    let restart: () -> Void
    let hear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(scale.displayName)
                        .font(.system(size: 34, weight: .semibold))
                        .tracking(-0.5)
                        .foregroundStyle(session.celebrating ? Theme.fifth : Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.45)
                    Text(scale.type.family.rawValue + (scale.type.aliases.first.map { " · also called " + $0 } ?? ""))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                HeartButton(on: settings.scaleFavorites.contains(scale.type.id)) { settings.toggleFavorite(scale.type) }
                    .help("Keep this scale at the top of the list")
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if settings.playbackEnabled {
                        Button(action: hear) {
                            CardActionLabel(symbol: session.hearingTask == nil ? "speaker.wave.2" : "stop.fill",
                                            title: session.hearingTask == nil ? "Hear it" : "Stop")
                        }
                        .buttonStyle(CardActionStyle(on: session.hearingTask != nil))
                        .help("Play this range as sound. It doesn't listen meanwhile.")
                    }
                    Button { move(false) } label: { CardActionLabel(symbol: "arrow.left.to.line", title: "Down") }
                        .buttonStyle(CardActionStyle())
                        .keyboardShortcut(session.choosing ? nil : KeyboardShortcut(.leftArrow, modifiers: []))
                        .disabled(!session.walker.canMoveDown)
                        .help("Move the range toward the nut (←)")
                    Button { move(true) } label: { CardActionLabel(symbol: "arrow.right.to.line", title: "Up") }
                        .buttonStyle(CardActionStyle())
                        .keyboardShortcut(session.choosing ? nil : KeyboardShortcut(.rightArrow, modifiers: []))
                        .disabled(!session.walker.canMoveUp)
                        .help("Move the range toward the body (→)")
                    Button(action: restart) { CardActionLabel(symbol: "arrow.counterclockwise", title: "Restart") }
                        .buttonStyle(CardActionStyle())
                        .help("Clear the lit notes and play this range again")
                }
            }
            HStack(spacing: scale.type.noteCount > 8 ? 4 : 8) {
                ForEach(Array(scale.notes.enumerated()), id: \.offset) { i, note in
                    NoteChip(name: note.pretty, step: scale.type.steps[i].description,
                             heard: (session.hearing ?? state.current).map { PitchClass($0) == note.pitchClass } ?? false,
                             missing: false)
                }
            }
            HStack(spacing: 14) {
                feedback
                Spacer(minLength: 0)
                Text((state.runs.count > 1 ? "\(state.run % 2 == 0 ? "Going up" : "Coming back"), run \(state.run + 1) of \(state.runs.count) · " : "")
                     + "\(state.played.count) of \(session.path.count) notes")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .contentTransition(.numericText())
                Capsule().fill(Theme.panelStroke)
                    .frame(width: 130, height: 6)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.fifth)
                            .frame(width: 130 * CGFloat(state.played.count) / CGFloat(max(session.path.count, 1)))
                    }
                    .animation(.easeOut(duration: 0.2), value: state.played.count)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .glassPanel(cornerRadius: 22)
    }

    private func name(_ midi: Int) -> String {
        let pc = PitchClass(midi)
        return scale.step(of: pc).map { scale.root.adding($0).pretty } ?? pc.spelled(settings.accidentalStyle).pretty
    }

    @ViewBuilder private var feedback: some View {
        if session.celebrating {
            Label("Nice!" + (state.seconds.map { String(format: " %.1f s", $0) } ?? "")
                  + (state.mistakes == 0 ? ", no wrong notes" : ""), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.fifth)
                .font(.system(size: 16, weight: .bold))
        } else if session.hearingTask != nil {
            Label("Playing the scale", systemImage: "speaker.wave.2")
                .foregroundStyle(Theme.accent)
                .font(.system(size: 14, weight: .semibold))
        } else if let error = session.playbackError {
            Label("Couldn't play it: \(error)", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.second)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
        } else if let wrong = state.wrong {
            Label("\(name(wrong)) isn't in this scale", systemImage: "xmark.circle.fill")
                .foregroundStyle(Theme.third)
                .font(.system(size: 14, weight: .semibold))
        } else if let outside = state.outside {
            Label("\(name(outside)) is in the scale, but outside this range", systemImage: "arrow.left.and.right")
                .foregroundStyle(Theme.second)
                .font(.system(size: 14, weight: .semibold))
        } else {
            Label(state.played.isEmpty ? "Play any note to begin" : (state.runs.count > 1 ? "Keep going" : "Keep going, in any order"), systemImage: "waveform")
                .foregroundStyle(Theme.textSecondary)
                .font(.system(size: 14, weight: .medium))
        }
    }
}

// MARK: Controls

private struct ScaleControls: View {
    @Environment(AppSettings.self) private var settings
    let session: ScaleSession
    let startFresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("When it's done").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Picker("When it's done", selection: Bindable(settings).scaleMovesOn) {
                    Text("Repeat").tag(false)
                    Text("Next range").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }
            Picker("Order", selection: Bindable(settings).scaleOrder) {
                Text("Down, then up").tag(RangeOrder.downThenUp)
                Text("Up, then down").tag(RangeOrder.upThenDown)
                Text("Random").tag(RangeOrder.random)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!settings.scaleMovesOn)
            .help("Which way the range moves along the neck. It turns around at each end.")
            HStack(spacing: 8) {
                StatTile(value: "\(session.stats.streak)", label: "Clean streak",
                         note: "Best \(session.personalBest)", noteColor: Theme.fifth)
                    .help("Ranges in a row without a wrong note. Your best ever is in green.")
                StatTile(value: "\(session.stats.completed)", label: "Completed", note: "\(session.stats.clean) clean")
                StatTile(value: session.stats.lastTime.map { String(format: "%.1fs", $0) } ?? "–", label: "Last time",
                         note: "first to last")
            }
            Button(action: startFresh) {
                Label("Start fresh", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
            }
            .buttonStyle(CardActionStyle())
            .help("Reset this session's streak and counts")
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassPanel(cornerRadius: 22)
    }
}

// MARK: Metronome

/// Start and stop, the tempo, tapping it in, and what the bar sounds like. The lights follow
/// the beat, the first one brighter.
private struct MetronomeBar: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio
    let metronome: Metronome
    /// Off while the scale list is open: its search field needs the keys.
    let shortcuts: Bool
    @State private var taps = TapTempo()

    private var output: String {
        let route = audio.outputRoute
        return "\(audio.preferredOutput()?.id ?? 0)|\(route.first)|\(route.stereo)"
    }

    var body: some View {
        @Bindable var settings = settings
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                Button { metronome.running ? metronome.stop() : start() } label: {
                    Image(systemName: metronome.running ? "stop.fill" : "metronome")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 40, height: 30)
                }
                .buttonStyle(CardActionStyle(on: metronome.running))
                .keyboardShortcut(shortcuts ? KeyboardShortcut(.space, modifiers: []) : nil)
                .help("Start or stop the metronome (space)")
                .accessibilityLabel(metronome.running ? "Stop the metronome" : "Start the metronome")
                nudge(-1, symbol: "minus", key: .downArrow)
                VStack(spacing: -1) {
                    Text("\(settings.metronomeTempo)")
                        .font(.system(size: 19, weight: .bold).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                    Text("BPM")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(width: 40)
                nudge(1, symbol: "plus", key: .upArrow)
                Slider(value: Binding(get: { Double(settings.metronomeTempo) },
                                      set: { settings.metronomeTempo = Int($0.rounded()) }),
                       in: Double(MetronomeVoice.tempoRange.lowerBound)...Double(MetronomeVoice.tempoRange.upperBound))
                    .controlSize(.small)
                    .frame(width: 96)
                    .accessibilityLabel("Tempo")
                Button {
                    if let tempo = taps.tap(at: ProcessInfo.processInfo.systemUptime) { settings.metronomeTempo = tempo }
                } label: {
                    Text("Tap").font(.system(size: 12, weight: .semibold)).frame(width: 40, height: 30)
                }
                .buttonStyle(CardActionStyle())
                .help("Tap a few times in time to set the tempo")
                Menu {
                    Picker("Beats in a bar", selection: $settings.metronomeBeats) {
                        ForEach(Array(MetronomeVoice.beatRange), id: \.self) { n in
                            Text(n == 1 ? "1 beat, no accent" : "\(n) beats").tag(n)
                        }
                    }
                    Picker("Clicks in a beat", selection: $settings.metronomeSubdivision) {
                        Text("Quarter notes").tag(1)
                        Text("Eighth notes").tag(2)
                        Text("Triplets").tag(3)
                        Text("Sixteenth notes").tag(4)
                    }
                } label: {
                    Text(settings.metronomeBeats == 1 ? "1 beat" : "\(settings.metronomeBeats) beats")
                        .font(.system(size: 12, weight: .semibold))
                }
                .pickerStyle(.inline)
                .frame(width: 94)
                .help("Beats in a bar, and clicks in each beat")
                Image(systemName: "speaker.wave.1")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                Slider(value: $settings.metronomeVolume, in: 0.05...1)
                    .controlSize(.mini)
                    .frame(width: 56)
                    .help("How loud the click is")
                    .accessibilityLabel("Metronome volume")
            }
            if let problem = metronome.problem {
                Text("Couldn't play it: \(problem)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.second)
                    .lineLimit(1)
                    .frame(height: 6)
            } else {
                lights
            }
        }
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassPanel(cornerRadius: 16)
        .onChange(of: [settings.metronomeTempo, settings.metronomeBeats, settings.metronomeSubdivision], initial: true) { _, _ in apply() }
        .onChange(of: settings.metronomeVolume, initial: true) { _, _ in apply() }
        .onChange(of: output) { _, _ in if metronome.running { start() } }
    }

    private func start() {
        metronome.start(device: audio.preferredOutput()?.id, route: audio.outputRoute)
    }

    private func apply() {
        metronome.voice.tempo = Double(settings.metronomeTempo)
        metronome.voice.beats = settings.metronomeBeats
        metronome.voice.subdivision = settings.metronomeSubdivision
        metronome.voice.volume = settings.metronomeVolume
    }

    private func nudge(_ by: Int, symbol: String, key: KeyEquivalent) -> some View {
        Button {
            let range = MetronomeVoice.tempoRange
            settings.metronomeTempo = min(max(settings.metronomeTempo + by, range.lowerBound), range.upperBound)
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 30)
        }
        .buttonStyle(CardActionStyle())
        .buttonRepeatBehavior(.enabled)
        .keyboardShortcut(shortcuts ? KeyboardShortcut(key, modifiers: []) : nil)
        .help(by > 0 ? "Faster (↑). Hold to keep going." : "Slower (↓). Hold to keep going.")
        .accessibilityLabel(by > 0 ? "Faster" : "Slower")
    }

    private var lights: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !metronome.running)) { _ in
            let now = metronome.running ? metronome.voice.currentBeat : -1
            HStack(spacing: 5) {
                ForEach(0..<settings.metronomeBeats, id: \.self) { i in
                    Capsule()
                        .fill(i == now ? (i == 0 ? Theme.fifth : Theme.accent) : Theme.textTertiary.opacity(0.4))
                        .frame(width: 26, height: 6)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Range selector

/// The fret numbers under the board, as a bar you drag to choose the range. It sits over a
/// `FretboardView` of the same size and uses the same geometry, so the numbers line up.
private struct FretRangeSelector: View {
    let range: ClosedRange<Int>
    let tuning: Tuning
    let fretCount: Int
    let leftHanded: Bool
    let change: (ClosedRange<Int>) -> Void
    @State private var drag: RangeDrag?

    var body: some View {
        GeometryReader { geo in
            let layout = FretboardLayout(size: geo.size, strings: tuning.stringCount, frets: fretCount, leftHanded: leftHanded)
            let height: CGFloat = 24
            ZStack(alignment: .topLeading) {
                let a = edges(range.lowerBound, layout), b = edges(range.upperBound, layout)
                let x0 = min(a.lowerBound, b.lowerBound), x1 = max(a.upperBound, b.upperBound)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.control)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.panelStroke, lineWidth: 1))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accent)
                    .overlay {
                        HStack {
                            grip
                            Spacer()
                            grip
                        }
                        .padding(.horizontal, 5)
                    }
                    .frame(width: x1 - x0)
                    .offset(x: x0)
                ForEach(0...fretCount, id: \.self) { f in
                    let cell = edges(f, layout)
                    Text("\(f)")
                        .font(.system(size: 11, weight: range.contains(f) ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(range.contains(f) ? Theme.onAccent : Theme.textSecondary)
                        .position(x: (cell.lowerBound + cell.upperBound) / 2, y: height / 2)
                }
            }
            .frame(width: geo.size.width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let active = drag ?? RangeDrag(range: range, at: fret(at: value.startLocation.x, layout), lastFret: fretCount)
                        drag = active
                        let new = active.range(at: fret(at: value.location.x, layout))
                        if new != range { change(new) }
                    }
                    .onEnded { _ in drag = nil }
            )
            .offset(y: layout.board.maxY + 6)
        }
    }

    private var grip: some View {
        Capsule().fill(Theme.onAccent.opacity(0.7)).frame(width: 3, height: 12)
    }

    /// The left and right edge of a fret's cell. Fret 0 is the open strings, beside the nut.
    private func edges(_ f: Int, _ layout: FretboardLayout) -> ClosedRange<CGFloat> {
        let a = f == 0 ? layout.mirror(layout.board.minX - 36) : layout.wireX(f - 1)
        let b = layout.wireX(f)
        return min(a, b)...max(a, b)
    }

    private func fret(at x: CGFloat, _ layout: FretboardLayout) -> Int {
        if let hit = (0...fretCount).first(where: { edges($0, layout).contains(x) }) { return hit }
        return layout.mirror(x) < layout.board.minX ? 0 : fretCount
    }
}

// MARK: Tab

/// The range written as tab, there and back as often as asked. Numbers light up as they are
/// played, and a bar marks each turn. When it would get too tight it shows fewer runs at a
/// time and turns the page as you play.
private struct ScaleTabStrip: View {
    let runs: [[FretPosition]]
    let tuning: Tuning
    let state: ScaleTracker.State
    /// The note being played back, counted from the start of the tab.
    let hearing: Int?

    private let lineGap: CGFloat = 15
    /// Narrowest column that keeps two-digit frets apart.
    private let narrowest: CGFloat = 19

    private struct Column: Identifiable {
        let id: Int
        let run: Int
        let position: FretPosition
        let turns: Bool
    }

    private var columns: [Column] {
        var all: [Column] = []
        for (r, run) in runs.enumerated() {
            for (i, p) in run.enumerated() {
                all.append(Column(id: all.count, run: r, position: p, turns: i == run.count - 1 && r < runs.count - 1))
            }
        }
        return all
    }

    /// The runs that fit side by side and include the one being played.
    private func shown(_ all: [Column], width: CGFloat) -> [Column] {
        let now = hearing.flatMap { all.indices.contains($0) ? all[$0].run : nil } ?? state.run
        for size in [runs.count, 2, 1] where size <= runs.count {
            let page = now / size * size
            let part = all.filter { $0.run >= page && $0.run < page + size }
            if size == 1 || CGFloat(part.count) * narrowest <= width { return part }
        }
        return all
    }

    var body: some View {
        let strings = tuning.stringCount
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                ForEach((0..<strings).reversed(), id: \.self) { s in
                    Text(tuning.stringNames[s])
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 18, height: lineGap)
                }
            }
            GeometryReader { geo in
                let part = shown(columns, width: geo.size.width)
                let step = min(geo.size.width / CGFloat(max(part.count, 1)), 80)
                ZStack(alignment: .topLeading) {
                    ForEach(0..<strings, id: \.self) { line in
                        Rectangle().fill(Theme.textTertiary.opacity(0.5))
                            .frame(width: geo.size.width, height: 1)
                            .offset(y: lineGap * (CGFloat(line) + 0.5))
                    }
                    ForEach(Array(part.enumerated()), id: \.element.id) { i, column in
                        if column.turns, i < part.count - 1 {
                            Rectangle().fill(Theme.textTertiary)
                                .frame(width: 1, height: lineGap * CGFloat(strings - 1))
                                .offset(x: step * CGFloat(i + 1), y: lineGap * 0.5)
                        }
                        number(column)
                            .position(x: step * (CGFloat(i) + 0.5), y: lineGap * (CGFloat(strings - 1 - column.position.string) + 0.5))
                    }
                }
            }
        }
        .frame(height: lineGap * CGFloat(strings))
    }

    private func number(_ column: Column) -> some View {
        let p = column.position
        let midi = tuning.midiNote(string: p.string, fret: p.fret)
        let now = hearing.map { $0 == column.id } ?? (midi == state.current && column.run == state.currentRun)
        let played = state.runs.indices.contains(column.run) && state.runs[column.run].contains(midi)
        return Text("\(p.fret)")
            .font(.system(size: 12.5, weight: now || played ? .bold : .semibold).monospacedDigit())
            .foregroundStyle(now ? Theme.onAccent : (played ? Theme.fifth : Theme.textPrimary))
            .padding(.horizontal, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(now ? Theme.fifth : Theme.panel))
            .shadow(color: Theme.fifth.opacity(now ? 0.9 : 0), radius: now ? 8 : 0)
            .scaleEffect(now ? 1.25 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: now)
            .animation(.easeOut(duration: 0.2), value: played)
    }
}
