import SwiftUI
import GuitarKit

/// Improvise mode: play a chord and it stays on screen, with fifteen chords that would sound
/// good next (five basic, five advanced, five inversions), each on its own little fretboard. After the first
/// chord it listens only for those fifteen: the one you play lights green, moves up to take the
/// chord's place, and fifteen new ideas appear. Start fresh begins again from any chord.
struct ImproviseView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AudioMonitor.self) private var audio

    /// Kept outside the view, so leaving Improvise and coming back resumes where you were.
    @Environment(ImproviseSession.self) private var session
    @Namespace private var moves

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Improvise")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Play a chord, then any of the \(session.ideaCount) ideas below. The one you play becomes your new chord.")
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
                    CurrentChordCard(session: session, moves: moves, goBack: goBack, moreIdeas: moreIdeas)
                        .frame(maxWidth: .infinity)
                    ImproviseControls(session: session, startFresh: startFresh)
                        .frame(width: 340)
                }
                .frame(height: 214)
                OptionsGrid(session: session, moves: moves)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .onAppear {
            audio.acquire()
            audio.followChords(true)
            session.openNotes = settings.tuning.openNotes
            // Anything the follower counted before now is old news.
            session.seenSequence = audio.followState.sequence
            loadShapes()
        }
        .onDisappear {
            audio.followChords(false)
            audio.release()
        }
        .onChange(of: audio.followState.sequence) { _, sequence in
            guard sequence != session.seenSequence else { return }
            session.seenSequence = sequence
            session.beginStrum(audio.followState.notes)
            // Named, but not yet heard strummed (one note and its overtones, or a melody
            // ringing on): wait. Once it is, the revision below takes it.
            guard audio.followState.strum else { return }
            session.strumSequence = sequence
            if let chord = audio.followState.chord { heard(chord, notes: session.heardNotes(now: audio.followState.notes), bassClear: audio.followState.bassClear) }
        }
        .onChange(of: audio.followState.revision) { _, _ in
            // More strings rang in after the chord was named, and the name grew (Gsus2 to
            // Gmaj9). Before it was an idea or the first chord: try it again. If it was the
            // first chord, show the fuller one.
            let state = audio.followState
            guard state.sequence == session.seenSequence, let chord = state.chord, !session.moving, state.strum else { return }
            if session.strumSequence != state.sequence {
                // Just heard strummed: take it as it was named.
                session.strumSequence = state.sequence
                if state.sequence != session.acceptedSequence { heard(chord, notes: session.heardNotes(now: state.notes), bassClear: state.bassClear) }
            } else if state.sequence != session.acceptedSequence {
                // Once the strum has settled, its notes were told from overtones by how they
                // faded: use them alone, and an idea must be whole.
                if state.settled { heard(chord, notes: state.notes, whole: true, bassClear: state.bassClear) }
                else { heard(chord, notes: session.heardNotes(now: state.notes), bassClear: state.bassClear) }
            } else if session.path.count == 1 {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { session.start(with: chord, notes: state.notes) }
                loadShapes()
            }
        }
        .onChange(of: audio.followState.sustained) { _, _ in
            // A faint open string's 12th that held long enough only now (see
            // `openStringAsTwelfth`): ask again for that rule alone, in a confirmed strum.
            let state = audio.followState
            guard state.sequence == session.seenSequence, state.sequence != session.acceptedSequence,
                  state.strum, session.current != nil, !session.moving, let chord = state.chord else { return }
            heard(chord, notes: state.settled ? state.notes : session.heardNotes(now: state.notes), bassClear: state.bassClear, twelfthOnly: true)
        }
        .onChange(of: audio.followState.notes) { _, notes in
            // Strings ring in and fade at different times (a faint F♯ can be gone by the time
            // the open E arrives). Keep count, so a renamed chord is checked against every note
            // heard more than once this strum. Checking on every change let overtones through.
            if audio.followState.sequence == session.seenSequence { session.countStrum(notes) }
            // Waiting on a fuller idea: look again as the notes fill in, and once they hold
            // still, decide.
            if session.holding, audio.followState.sequence == session.seenSequence, let chord = audio.followState.chord {
                heard(chord, notes: session.heardNotes(now: notes), bassClear: audio.followState.bassClear)
                if session.holding { waitForQuiet() }
            }
            // The chord's notes fill in just after it's named; show the shape that matches.
            guard audio.followState.sequence == session.acceptedSequence, session.refine() else { return }
            if let chord = session.current, let list = session.voicings[chord.id] {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    session.voicingIndex[chord.id] = session.pick(list, for: chord)
                }
            }
        }
        .onChange(of: session.showInversions) { _, _ in loadShapes() }
        .onChange(of: settings.tuningID) { _, _ in
            session.openNotes = settings.tuning.openNotes
            session.voicings = [:]
            session.voicingIndex = [:]
            // The follower needs the new lowest string too, or a dropped low string is ignored.
            audio.followChords(true)
            loadShapes()
        }
        .onReceive(NotificationCenter.default.publisher(for: .layoutSnapshotDemo)) { _ in
            // Layout snapshots: a G chord, as if played.
            if let major = ChordType.all.first(where: { $0.id == "maj" }) {
                session.startFresh()
                heard(Chord(root: PitchClass(7), type: major))
            }
        }
    }

    // MARK: Flow

    private func heard(_ chord: Chord, notes: [Int] = [], whole: Bool = false, bassClear: Bool = true, settled: Bool = false,
                       twelfthOnly: Bool = false) {
        guard !session.moving else { return }
        session.openNotes = settings.tuning.openNotes
        session.sustainedNotes = audio.followState.sustained
        if session.current == nil {
            session.acceptedSequence = session.seenSequence
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { session.start(with: chord, notes: notes) }
            loadShapes()
            return
        }
        // After the first chord, only the fifteen ideas count.
        guard let option = session.option(matching: chord, notes: notes, whole: whole, bassClear: bassClear, notesFirst: settled, twelfthOnly: twelfthOnly) else {
            if twelfthOnly { return }
            if !session.holding { withAnimation(.easeOut(duration: 0.2)) { session.offList = chord } }
            return
        }
        // A fuller idea on screen holds every note heard and one or two more: the strum may
        // still be ringing in (Gmaj7 heard before its F♯ arrives, with Gmaj7/F♯ an idea).
        // Wait until the notes hold still, then decide.
        if !settled, !whole, !twelfthOnly, session.fuller(than: option, heard: chord, notes: notes, bassClear: bassClear) != nil {
            if !session.holding { session.holding = true; waitForQuiet() }
            return
        }
        session.holding = false
        session.quietCheck?.cancel()
        session.acceptedSequence = session.seenSequence
        session.played(option, notes: notes)
        // Let the green show, then move it up and deal new ideas.
        Task {
            try? await Task.sleep(for: .milliseconds(850))
            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { session.advance(to: option) }
            loadShapes()
        }
    }

    /// While holding: once the notes have held still a moment, the strum is in. Take the
    /// idea its notes make.
    private func waitForQuiet() {
        session.quietCheck?.cancel()
        let sequence = session.seenSequence
        session.quietCheck = Task {
            try? await Task.sleep(for: .seconds(ImproviseSession.quietTime))
            guard !Task.isCancelled, session.holding, session.seenSequence == sequence,
                  audio.followState.sequence == sequence, let chord = audio.followState.chord else { return }
            session.holding = false
            heard(chord, notes: session.heardNotes(now: audio.followState.notes), bassClear: audio.followState.bassClear, settled: true)
        }
    }

    private func goBack() {
        guard !session.moving else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { session.undo() }
        loadShapes()
    }

    private func moreIdeas() {
        guard !session.moving else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { session.moreIdeas() }
        loadShapes()
    }

    private func startFresh() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { session.startFresh() }
    }

    /// Finds shapes for the chord on screen and the fifteen ideas, off the main thread.
    private func loadShapes() {
        let chords = [session.current].compactMap { $0 } + session.options.map(\.chord)
        for chord in chords where session.voicings[chord.id] == nil && !session.loading.contains(chord.id) {
            session.loading.insert(chord.id)
            let tuning = settings.tuning
            Task {
                let found = await Task.detached(priority: .userInitiated) {
                    VoicingGenerator.voicings(for: chord, tuning: tuning)
                }.value
                session.loading.remove(chord.id)
                session.voicings[chord.id] = found
                if session.voicingIndex[chord.id] == nil || chord.id == session.current?.id {
                    session.voicingIndex[chord.id] = session.pick(found, for: chord)
                }
            }
        }
    }
}

// MARK: Session

/// Everything about the Improvise session that should survive leaving the page.
@MainActor
@Observable
final class ImproviseSession {
    /// The chord on screen. After the first, it only changes when you play one of the ideas.
    private(set) var current: Chord?
    /// Chords you moved through, oldest first, the current one last.
    private(set) var path: [Chord] = []
    private(set) var key: MusicalKey?
    private(set) var basic: [ChordSuggestion] = []
    private(set) var advanced: [ChordSuggestion] = []
    /// Chords of the key with another chord tone in the bass, for a smooth bass line.
    private(set) var inversions: [ChordSuggestion] = []
    var options: [ChordSuggestion] { basic + advanced + inversions }
    /// The third row of ideas, inversions. On by default; a switch turns it off (two rows).
    var showInversions = UserDefaults.standard.object(forKey: "improviseInversions") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showInversions, forKey: "improviseInversions")
            refresh()
        }
    }
    var ideaCount: Int { showInversions ? 15 : 10 }
    /// Which ideas come up; More ideas turns it.
    private var variation = 0
    /// The idea just played, lit green while it moves up.
    private(set) var playedOption: String?
    var moving: Bool { playedOption != nil }
    /// Something heard that isn't one of the fifteen.
    var offList: Chord?
    private(set) var stats = ImproviseStats()
    private var shownAt = Date()
    /// Last follower count this page has acted on.
    @ObservationIgnored var seenSequence = 0
    /// The follower count of the last chord that was taken (the first chord, or an idea).
    @ObservationIgnored var acceptedSequence = -1

    /// Shapes for each chord and which one is shown.
    var voicings: [String: [Voicing]] = [:]
    var voicingIndex: [String: Int] = [:]
    @ObservationIgnored var loading = Set<String>()
    /// Where the hand is on the neck: ideas are shown near here.
    private(set) var handFret = 0
    /// The guitar's open strings (MIDI), to turn shapes into notes.
    @ObservationIgnored var openNotes: [Int] = []
    /// The follower's sustained notes for this strum (see `ChordFollower.State.sustained`).
    @ObservationIgnored var sustainedNotes: Set<Int> = []
    /// Notes heard in the chord you played, to show it in the shape you used.
    @ObservationIgnored private var playedNotes: [Int] = []
    /// When each note now ringing in the latest strum came in, and how long the others rang.
    @ObservationIgnored private var ringing: [Int: Date] = [:]
    @ObservationIgnored private var rang: [Int: TimeInterval] = [:]
    /// How long a note must ring to count toward the shape once it's gone. A pick's overtones
    /// can come and go in a few hundredths of a second.
    static let ringTime = 0.2
    /// How many updates of the latest strum each note was in.
    @ObservationIgnored private var strumCounts: [Int: Int] = [:]
    func beginStrum(_ notes: [Int]) {
        strumCounts = [:]; ringing = [:]; rang = [:]
        countStrum(notes)
        holding = false; quietCheck?.cancel()
    }
    /// The follower count of the last chord heard strummed.
    @ObservationIgnored var strumSequence = -1
    /// Waiting for a strum to ring in, as a fuller idea may be on the way.
    @ObservationIgnored var holding = false
    @ObservationIgnored var quietCheck: Task<Void, Never>?
    /// How long the notes must hold still before a held strum is decided.
    static let quietTime = 0.15
    func countStrum(_ notes: [Int]) {
        for n in notes { strumCounts[n, default: 0] += 1 }
        let now = Date()
        for (n, since) in ringing where !notes.contains(n) {
            rang[n, default: 0] += now.timeIntervalSince(since)
            ringing[n] = nil
        }
        for n in notes where ringing[n] == nil { ringing[n] = now }
    }
    /// The notes ringing now, plus those that rang long enough this strum and have faded.
    private var shapeNotes: [Int] {
        Set(ringing.keys).union(rang.filter { $0.value >= Self.ringTime }.keys).sorted()
    }
    /// The notes now, plus any heard in at least two updates of this strum.
    func heardNotes(now: [Int]) -> [Int] {
        Set(now).union(strumCounts.filter { $0.value >= 2 }.keys).sorted()
    }
    /// The idea played and how it was heard, until it moves up.
    @ObservationIgnored private var pendingNotes: [Int] = []

    /// Longest run of ideas followed, ever.
    private(set) var personalBest: Int
    @ObservationIgnored private let defaults: UserDefaults
    private static let bestKey = "improvisePersonalBest"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        personalBest = defaults.integer(forKey: Self.bestKey)
    }

    var previous: Chord? { path.count >= 2 ? path[path.count - 2] : nil }

    func voicing(for chord: Chord) -> Voicing? {
        guard let list = voicings[chord.id], !list.isEmpty else { return nil }
        return list[min(voicingIndex[chord.id] ?? 0, list.count - 1)]
    }

    func start(with raw: Chord, notes: [Int] = []) {
        let chord = Self.respelled(raw, style: Improviser.guessKey([raw])?.style ?? .sharps)
        playedNotes = notes
        current = chord
        path = [chord]
        offList = nil
        handFret = 0
        // Shapes already found for this chord (it was an idea, or played before): show the one
        // that matches what was played now, not the one picked last time.
        if let list = voicings[chord.id] {
            voicingIndex[chord.id] = pick(list, for: chord)
            if let v = voicing(for: chord) { handFret = v.baseFret }
        }
        refresh()
    }

    /// The idea that matches what was heard. A bare root and fifth matches only a power-chord idea.
    /// With `notesFirst`, the notes decide when they hold tones the name lacks (the name was
    /// given before they rang in).
    func option(matching heard: Chord, notes: [Int] = [], whole: Bool = false, bassClear: Bool = true, notesFirst: Bool = false,
                twelfthOnly: Bool = false) -> ChordSuggestion? {
        // A slash-chord idea (an inversion) counts only when the bass was clearly the lowest note.
        let options = bassClear ? self.options : self.options.filter { $0.chord.bass == nil }
        if twelfthOnly { return twelfthOption(options, notes: notes, strict: true) }
        let nameBehind = notesFirst && !Set(notes.map { PitchClass($0) }).isSubset(of: heard.pitchClasses)
        if !nameBehind, let exact = options.first(where: { $0.chord.sameSound(as: heard) }) { return exact }
        // An open string heard only as its 3rd partial: open D3 a whole tone over C3 can't be
        // told from it, and shows only as A4 (Gsus4 3-3-0-0-1-3 heard as C5/G or Gsus2sus4).
        // With the D in place of that A, the notes are exactly the idea's.
        if let open = twelfthOption(options, notes: notes) { return open }
        // A power chord is only ever a power-chord idea: root and 5th aren't C or Cm, and the
        // 5th's overtone (C G plus a faint D) isn't Gsus4 or Csus2.
        if heard.type.id == "5" { return nil }
        // The same notes under another name (A D F♯ G E is both D(add9,add11)/A and A13sus4):
        // an idea whose tones cover what was played, and nothing played outside them.
        let pcs = notes.isEmpty ? heard.pitchClasses : Set(notes.map { PitchClass($0) })
        let bass = notes.min().map { PitchClass($0) } ?? heard.bassPitch
        // One added color tone of your own (an open string's 9th, 11th or 6th) still counts:
        // D A D F♯ G with the high E open is still the Dadd11 idea.
        let byNotes = options.filter { o in
            let extra = pcs.subtracting(o.chord.pitchClasses)
            let colorOnly = extra.count <= 1 && extra.allSatisfy { [2, 5, 9].contains($0.semitones(above: o.chord.root.pitchClass)) }
            // The lowest note must be one of the idea's own tones, so Am7 (A C E G) isn't
            // taken as C plus a 6th, nor Em7 as G.
            let needed = whole && !extra.isEmpty ? o.chord.pitchClasses : o.chord.requiredPitchClasses
            // In the bass, a root-position idea takes its root, 3rd or 5th (♭5 and ♯5 too): G
            // under A C (G A C D) is no Am7, that would be Am7/G, an inversion of its own.
            let rootish = o.chord.bass != nil || [0, 3, 4, 6, 7, 8].contains(bass.semitones(above: o.chord.root.pitchClass))
            return needed.isSubset(of: pcs) && colorOnly && rootish
                && o.chord.pitchClasses.contains(bass)
                && (o.chord.bass == nil || o.chord.bassPitch == bass)
        }
        func fit(_ o: ChordSuggestion) -> Int {
            (o.chord.bassPitch == bass ? 2 : 0) + (pcs.isSubset(of: o.chord.pitchClasses) ? 1 : 0)
        }
        return byNotes.max(by: { fit($0) < fit($1) })
    }

    private func twelfthOption(_ options: [ChordSuggestion], notes: [Int], strict: Bool = false) -> ChordSuggestion? {
        Self.openStringAsTwelfth(options, notes: notes, openNotes: openNotes, sustained: sustainedNotes, strict: strict, plays: { o, note in
            guard let v = self.voicing(for: o.chord) else { return false }
            return v.frets.indices.contains { $0 < self.openNotes.count && v.frets[$0] == 0 && self.openNotes[$0] == note }
        })
    }

    /// The idea an open string completes when it was heard only as its 12th (see `option`):
    /// the open string is the idea's tone but not heard, its 12th is heard and is no tone of
    /// the idea nor another note's harmonic, and swapping one for the other gives exactly the
    /// idea's notes, bass included.
    /// The 12th may also be a faint note the detector held for several readings in a row
    /// (`sustained`), short of `notes`; then only an idea whose shape plays that open string
    /// (`plays`) counts.
    /// `strict` holds a 12th in `notes` to the faint one's limits too.
    static func openStringAsTwelfth(_ options: [ChordSuggestion], notes: [Int], openNotes: [Int],
                                    sustained: Set<Int> = [], strict: Bool = false,
                                    plays: (ChordSuggestion, Int) -> Bool = { _, _ in false }) -> ChordSuggestion? {
        let heard = Set(notes)
        for open in openNotes where !heard.contains(open) && (heard.contains(open + 19) || sustained.contains(open + 19)) {
            let twelfth = open + 19
            let onlySustained = !heard.contains(twelfth)
            // From a faint 12th, or when asked again late in a strum, only a power chord over
            // its 5th grows this way, and only into the sus4 on that bass (G C, C5/G, to Gsus4
            // with the open D): a C5 isn't made Csus2, nor a C♯5 with a stray B C♯m/E.
            let narrow = onlySustained || strict
            if narrow {
                let rest = heard.subtracting([twelfth]), pcs = Set(rest.map { PitchClass($0) })
                guard let low = rest.min(), pcs.count == 2, pcs.contains(PitchClass(low) + 5) else { continue }
            }
            guard !heard.contains(where: { m in m < twelfth && [12, 19, 24, 28, 31].contains(twelfth - m) }) else { continue }
            let fixed = heard.subtracting([twelfth]).union([open])
            let pcs = Set(fixed.map { PitchClass($0) })
            guard let low = fixed.min() else { continue }
            if let o = options.first(where: { o in
                o.chord.pitchClasses == pcs && !o.chord.pitchClasses.contains(PitchClass(twelfth))
                    && o.chord.bassPitch == PitchClass(low)
                    && (!narrow || (o.chord.type.id == "sus4" && o.chord.bass == nil && plays(o, open)))
            }) { return o }
        }
        return nil
    }

    /// Another idea that holds every note heard and one or two more, with the heard bass as
    /// one of its tones: the strum may still be ringing in.
    func fuller(than got: ChordSuggestion, heard: Chord, notes: [Int], bassClear: Bool) -> ChordSuggestion? {
        let options = bassClear ? self.options : self.options.filter { $0.chord.bass == nil }
        let pcs = notes.isEmpty ? heard.pitchClasses : Set(notes.map { PitchClass($0) })
        let bass = notes.min().map { PitchClass($0) } ?? heard.bassPitch
        return options.first { o in
            o.id != got.id && o.chord.pitchClasses.isStrictSuperset(of: pcs) && o.chord.pitchClasses.count - pcs.count <= 2
                && o.chord.pitchClasses.contains(bass) && (o.chord.bass == nil || o.chord.bassPitch == bass)
        }
    }

    /// Fuller notes for the chord just heard. Returns true when the chord on screen should
    /// be shown again in a better-matching shape.
    func refine() -> Bool {
        // Every string this strum rang, not just the ones still ringing: once the low string
        // fades, the notes left also fit a smaller shape higher up.
        let strum = shapeNotes
        if moving { pendingNotes = strum; return false }
        guard current != nil, strum != playedNotes else { return false }
        playedNotes = strum
        return true
    }

    func played(_ option: ChordSuggestion, notes: [Int] = []) {
        pendingNotes = shapeNotes.isEmpty ? notes : shapeNotes
        playedOption = option.id
        offList = nil
        stats.followed += 1
        stats.streak += 1
        stats.times.append(Date().timeIntervalSince(shownAt))
        if stats.streak > personalBest {
            personalBest = stats.streak
            defaults.set(personalBest, forKey: Self.bestKey)
        }
    }

    func advance(to option: ChordSuggestion) {
        playedNotes = pendingNotes
        current = option.chord
        // Show it the way it was played, and keep the next ideas near there.
        if let list = voicings[option.chord.id] { voicingIndex[option.chord.id] = pick(list, for: option.chord) }
        if let v = voicing(for: option.chord) { handFret = v.baseFret }
        path.append(option.chord)
        if path.count > 24 { path.removeFirst(path.count - 24) }
        playedOption = nil
        variation = 0
        refresh()
    }

    func moreIdeas() {
        guard current != nil else { return }
        variation += 1
        refresh()
    }

    /// Back to the chord before, with fresh ideas for it.
    func undo() {
        guard path.count >= 2 else { return }
        path.removeLast()
        current = path.last
        playedNotes = []
        stats.streak = 0
        offList = nil
        if let c = current, let v = voicing(for: c) { handFret = v.baseFret }
        refresh()
    }

    /// Clears the chord so the next one you play starts a new run. The best streak stays.
    func startFresh() {
        current = nil
        path = []
        variation = 0
        playedOption = nil
        offList = nil
        stats = ImproviseStats()
        holding = false; quietCheck?.cancel()
        handFret = 0
        playedNotes = []
        refresh()
    }

    private func refresh() {
        guard let chord = current else { key = nil; basic = []; advanced = []; inversions = []; return }
        let result = Improviser.suggest(after: chord, history: path, variation: variation)
        key = result.key
        basic = result.basic
        advanced = result.advanced
        inversions = showInversions ? Improviser.inversions(after: chord, history: path, variation: variation, excluding: basic + advanced) : []
        shownAt = Date()
        // Shapes for the new ideas are spread around the neck.
        for o in options {
            if let list = voicings[o.chord.id] { voicingIndex[o.chord.id] = pick(list, for: o.chord) }
        }
    }

    private static func respelled(_ raw: Chord, style: AccidentalStyle) -> Chord {
        let chord = Chord(root: raw.root.pitchClass, type: raw.type, style: style)
        return raw.bassPitch == raw.root.pitchClass ? chord : chord.withBass(raw.bassPitch, style: style)
    }

    /// A playable shape for a chord on screen. The ideas are spread over the neck: the first
    /// basic idea sits where the hand is, the others aim at different positions (open, 3rd,
    /// 5th, 7th, 8th, 10th fret...), turned by More ideas. Only shapes close to the easiest
    /// one (or plain barre shapes) count as playable.
    func pick(_ voicings: [Voicing], for chord: Chord) -> Int {
        guard !voicings.isEmpty else { return 0 }
        if chord.id == current?.id, !playedNotes.isEmpty, !openNotes.isEmpty {
            return Self.matching(voicings, notes: playedNotes, openNotes: openNotes)
        }
        guard let slot = options.firstIndex(where: { $0.chord.id == chord.id }) else {
            return Self.nearest(voicings, to: handFret)
        }
        let spots = [handFret, 0, 5, 8, 3, 10, 7, 12]
        let target = slot == 0 ? handFret : spots[(slot + variation) % spots.count]
        let pool = Array(voicings.prefix(40))
        let easiest = pool.map(\.difficulty).min() ?? 0
        // Open chords score near 0, so a fixed floor keeps barre shapes up the neck in play.
        let playable = pool.indices.filter { pool[$0].difficulty <= max(easiest + 2.5, 5) }
        func cost(_ i: Int) -> Double { Double(abs(pool[i].baseFret - target)) + 0.15 * Double(i) }
        return playable.min { cost($0) < cost($1) } ?? 0
    }

    /// The shape whose notes best match the notes heard: same chord, but which strings and
    /// frets. Notes heard that the shape lacks count a little against it, shape notes not
    /// heard count more.
    static func matching(_ voicings: [Voicing], notes: [Int], openNotes: [Int]) -> Int {
        let heard = Set(notes)
        let pool = Array(voicings.prefix(80))
        let easiest = pool.map(\.difficulty).min() ?? 0
        // Only shapes people actually play: odd stretches that happen to fit the notes lose.
        let playable = pool.indices.filter { pool[$0].difficulty <= max(easiest + 2.5, 5) }
        func score(_ i: Int) -> Double {
            let v = pool[i]
            let list = v.frets.enumerated().compactMap { s, f in f.flatMap { f in openNotes.indices.contains(s) ? openNotes[s] + f : nil } }
            let played = Set(list)
            let hit = played.intersection(heard).count
            let missing = played.subtracting(heard).count
            let extra = heard.subtracting(played).count
            // Two strings on the same pitch is rare in a shape someone actually plays.
            let unison = list.count - played.count
            return Double(hit) - 0.5 * Double(missing) - 0.3 * Double(extra) - 0.6 * Double(unison) - 0.08 * v.difficulty
        }
        return playable.max { score($0) < score($1) } ?? 0
    }

    /// The easiest shape near the hand: shapes are sorted easiest first, so distance up the
    /// neck is traded off against how far down the list a shape is.
    static func nearest(_ voicings: [Voicing], to fret: Int) -> Int {
        guard !voicings.isEmpty else { return 0 }
        let pool = Array(voicings.prefix(12))
        func cost(_ i: Int) -> Double { Double(abs(pool[i].baseFret - fret)) + 0.6 * Double(i) }
        return pool.indices.min { cost($0) < cost($1) } ?? 0
    }
}

struct ImproviseStats {
    var followed = 0
    var streak = 0
    var times: [Double] = []
    var averageTime: Double? { times.isEmpty ? nil : times.suffix(20).reduce(0, +) / Double(min(times.count, 20)) }
}

private extension Chord {
    /// The same chord whatever its spelling (C♯ or D♭).
    func sameSound(as other: Chord) -> Bool {
        root.pitchClass == other.root.pitchClass && type.id == other.type.id && bassPitch == other.bassPitch
    }
}

// MARK: Current chord

private struct CurrentChordCard: View {
    @Environment(Favorites.self) private var favorites
    @Bindable var session: ImproviseSession
    let moves: Namespace.ID
    let goBack: () -> Void
    let moreIdeas: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("YOUR CHORD")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.textTertiary)
                if let chord = session.current {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(chord.prettySymbol)
                            .font(.system(size: 54, weight: .semibold))
                            .tracking(-1)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .matchedGeometryEffect(id: "symbol-" + chord.id, in: moves)
                        HeartButton(on: favorites.contains(chord, session.voicing(for: chord))) {
                            favorites.toggle(chord, session.voicing(for: chord))
                        }
                        .help("Favorite this chord and shape")
                    }
                    HStack(spacing: 8) {
                        Text(chord.displayName)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        if let key = session.key {
                            Text(key.description)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                                .help("The key your chords seem to be in")
                        }
                    }
                } else {
                    Text("Play any chord")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("It stays here while you pick where to go next.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                PathStrip(path: session.path)
                feedback
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 8) {
                    let prevName = session.previous?.prettySymbol
                    Button(action: goBack) {
                        CardActionLabel(symbol: "backward.end", title: prevName ?? "Previous")
                    }
                    .buttonStyle(CardActionStyle())
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(session.previous == nil)
                    .help(prevName.map { "Go back to \($0) and new ideas for it (←)" } ?? "Go back to the chord before (←)")
                    Button(action: moreIdeas) {
                        CardActionLabel(symbol: "sparkles", title: "More ideas")
                    }
                    .buttonStyle(CardActionStyle())
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(session.current == nil)
                    .help("\(session.ideaCount) different ideas for this chord (→)")
                }
                if let chord = session.current, let voicing = session.voicing(for: chord) {
                    MiniNeck(chord: chord, voicing: voicing)
                        .frame(maxHeight: .infinity)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 300)
        }
        .padding(20)
        .glassPanel(cornerRadius: 22)
    }

    @ViewBuilder private var feedback: some View {
        if session.moving {
            Label("Nice move!", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.fifth)
                .font(.system(size: 14, weight: .bold))
        } else if let off = session.offList {
            Label("Heard \(off.prettySymbol). Play one of the ideas, or Start fresh.", systemImage: "ear")
                .foregroundStyle(Theme.second)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        } else {
            Label(session.current == nil ? "Listening for your first chord" : "Listening for one of the \(session.ideaCount) ideas",
                  systemImage: "waveform")
                .foregroundStyle(Theme.textSecondary)
                .font(.system(size: 13.5, weight: .medium))
        }
    }
}

/// The chords you moved through, oldest on the left, the current one lit.
private struct PathStrip: View {
    let path: [Chord]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chips(8)
            chips(6)
            chips(4)
            chips(2)
        }
        .frame(height: 26, alignment: .leading)
        .opacity(path.count > 1 ? 1 : 0)
    }

    private func chips(_ n: Int) -> some View {
        let items = Array(path.suffix(n).enumerated())
        return HStack(spacing: 6) {
            ForEach(items, id: \.offset) { i, chord in
                let last = i == items.count - 1
                if i > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                }
                Text(chord.prettySymbol)
                    .font(.system(size: 12, weight: last ? .bold : .semibold))
                    .foregroundStyle(last ? Theme.onAccent : Theme.controlText)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(last ? Theme.accent : Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(last ? Color.clear : Theme.panelStroke, lineWidth: 1))
            }
        }
    }
}

// MARK: The fifteen ideas

private struct OptionsGrid: View {
    @Bindable var session: ImproviseSession
    let moves: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Basic", note: "Inside the key", items: session.basic)
            row("Advanced", note: "Color, borrowed and surprises", items: session.advanced)
            if session.showInversions {
                row("Inversions", note: "Another chord tone in the bass", items: session.inversions)
            }
        }
        .padding(18)
        .glassPanel(cornerRadius: 22)
        .overlay {
            if session.options.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Theme.accent)
                    Text("\(session.ideaCount) ideas appear here after your first chord")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    /// The row's title sits at its side, so the three rows of cards get the height.
    private func row(_ title: String, note: String, items: [ChordSuggestion]) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(note).font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 84, alignment: .leading)
            HStack(spacing: 10) {
                ForEach(0..<5, id: \.self) { i in
                    if items.indices.contains(i) {
                        OptionCard(option: items[i], session: session, moves: moves)
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.control.opacity(0.5))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.panelStroke, lineWidth: 1))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 210)
        }
        .opacity(session.options.isEmpty ? 0 : 1)
    }
}

private struct OptionCard: View {
    @Environment(Favorites.self) private var favorites
    let option: ChordSuggestion
    @Bindable var session: ImproviseSession
    let moves: Namespace.ID

    private var played: Bool { session.playedOption == option.id }

    var body: some View {
        let chord = option.chord
        let voicing = session.voicing(for: chord)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(chord.prettySymbol)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(played ? Theme.fifth : Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
                    .matchedGeometryEffect(id: "symbol-" + chord.id, in: moves)
                // The numeral gives way first when the name is long (Cmaj7♯11).
                ViewThatFits(in: .horizontal) {
                    Text(option.numeral)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                    Color.clear.frame(width: 0, height: 0)
                }
                Spacer(minLength: 0)
                if played {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.fifth)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    HeartButton(on: favorites.contains(chord, voicing), size: 13) { favorites.toggle(chord, voicing) }
                        .help("Favorite this chord and shape")
                }
            }
            Text(option.reason)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
                .help(option.reason)
            if let voicing {
                MiniNeck(chord: chord, voicing: voicing, compactBadge: true)
                    .frame(maxHeight: .infinity)
                    .padding(.top, 3)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(played ? Theme.fifth.opacity(0.16) : Theme.control))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(played ? Theme.fifth : Theme.panelStroke, lineWidth: played ? 2 : 1))
        .shadow(color: Theme.fifth.opacity(played ? 0.5 : 0), radius: 10)
        .animation(.easeOut(duration: 0.2), value: played)
    }
}

/// A short stretch of fretboard around a chord shape: where to put your fingers.
struct MiniNeck: View {
    @Environment(AppSettings.self) private var settings
    let chord: Chord
    let voicing: Voicing
    /// Frets shown.
    var span = 5
    /// The yellow starting-fret badge under the neck, at the first fret shown.
    var showsBadge = true
    /// A smaller badge in a tighter strip under the neck (idea cards), so the neck keeps its height.
    var compactBadge = false

    static func firstFret(of voicing: Voicing, span: Int = 5) -> Int {
        let fretted = voicing.frets.compactMap { $0 }.filter { $0 > 0 }
        guard let high = fretted.max() else { return 1 }
        return high <= span ? 1 : max(1, fretted.min() ?? 1)
    }
    private var firstFret: Int { Self.firstFret(of: voicing, span: span) }

    var body: some View {
        let tuning = settings.tuning
        let palette = settings.fretboardShade.palette
        let left = settings.leftHanded
        let first = firstFret
        let span = span
        let markers = ChordMarkers.markers(for: voicing, chord: chord, tuning: tuning, style: settings.labelStyle)
        let barres = settings.labelStyle == .fingers ? voicing.barres.filter { $0.finger == 1 } : []
        GeometryReader { geo in
            let strings = tuning.stringCount
            let gutter: CGFloat = 18, bottom: CGFloat = showsBadge ? (compactBadge ? 15 : 19) : 3, top: CGFloat = 2
            let board = CGRect(x: gutter, y: top, width: geo.size.width - gutter - 4, height: geo.size.height - top - bottom)
            let spacing = board.height / CGFloat(strings)
            let fretW = board.width / CGFloat(span)
            let dot = min(spacing * 1.08, fretW * 0.72, 26)
            let mirror: (CGFloat) -> CGFloat = { left ? geo.size.width - $0 : $0 }
            let y: (Int) -> CGFloat = { s in board.minY + spacing * (CGFloat(strings - 1 - s) + 0.5) }
            let x: (Int) -> CGFloat = { f in
                f == 0 ? mirror(board.minX - 9) : mirror(board.minX + (CGFloat(f - first) + 0.5) * fretW)
            }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    // The wood ends at the two outer strings, so no edge passes for a string.
                    let rect = CGRect(x: left ? size.width - board.maxX : board.minX, y: y(strings - 1) - 2,
                                      width: board.width, height: y(0) - y(strings - 1) + 4)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(palette.fill))
                    for i in 0...span {
                        let wx = mirror(board.minX + CGFloat(i) * fretW)
                        var p = Path()
                        p.move(to: CGPoint(x: wx, y: rect.minY))
                        p.addLine(to: CGPoint(x: wx, y: rect.maxY))
                        let isNut = i == 0 && first == 1
                        ctx.stroke(p, with: .color(isNut ? palette.nut : palette.fret), lineWidth: isNut ? 4 : 1.5)
                    }
                    for s in 0..<strings {
                        var p = Path()
                        p.move(to: CGPoint(x: rect.minX, y: y(s)))
                        p.addLine(to: CGPoint(x: rect.maxX, y: y(s)))
                        ctx.stroke(p, with: .color(palette.string.opacity(0.85)),
                                   lineWidth: 0.8 + CGFloat(strings - 1 - s) * 0.12)
                    }
                }
                ForEach(0..<strings, id: \.self) { s in
                    if voicing.frets.indices.contains(s), voicing.frets[s] == nil {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundStyle(Theme.muted)
                            .position(x: mirror(board.minX - 9), y: y(s))
                    }
                }
                if showsBadge {
                    FretPositionBadge(fret: first, size: compactBadge ? 9.5 : 11)
                        .position(x: mirror(board.minX + fretW * 0.5), y: board.maxY + (compactBadge ? 8 : 10))
                }
                ForEach(barres) { barre in
                    Capsule()
                        .fill(palette.barre.opacity(palette.barreOpacity))
                        .frame(width: dot * 0.6, height: abs(y(barre.fromString) - y(barre.toString)) + dot * 0.6)
                        .position(x: x(barre.fret), y: (y(barre.fromString) + y(barre.toString)) / 2)
                }
                ForEach(markers) { m in
                    NoteDot(marker: m, diameter: m.isOpen ? dot * 0.8 : dot, palette: palette, labelScale: 0.62)
                        .position(x: x(m.fret), y: y(m.string))
                }
            }
        }
        .accessibilityLabel("\(chord.displayName), \(voicing.spacedShape)")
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
                StatTile(value: "\(session.stats.streak)", label: "Streak",
                         note: "Best \(session.personalBest)", noteColor: Theme.fifth)
                    .help("Ideas played in a row. Your longest ever is in green.")
                StatTile(value: "\(session.stats.followed)", label: "Moves", note: session.path.count == 1 ? "1 chord" : "\(session.path.count) chords")
                    .help("How many times you played one of the ideas")
                StatTile(value: session.stats.averageTime.map { String(format: "%.1fs", $0) } ?? "–", label: "Avg time",
                         note: "last 20")
                    .help("Time from new ideas appearing to playing one")
            }
            HStack(spacing: 10) {
                Button(action: startFresh) {
                    Label("Start fresh", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                }
                .buttonStyle(CardActionStyle())
                .help("Clear your chord; the next chord you play starts a new run")
                Toggle(isOn: $session.showInversions) {
                    Text("Inversions").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
                .help("Show a third row of ideas: inversions, with another chord tone in the bass")
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassPanel(cornerRadius: 22)
    }
}
