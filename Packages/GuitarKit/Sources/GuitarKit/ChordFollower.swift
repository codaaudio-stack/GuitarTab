import Foundation

/// Follows what the player strums, chord by chord, for Improvise: after each new strum it
/// names the chord once the reading settles. Runs on the analysis thread; read from any thread.
public final class ChordFollower: @unchecked Sendable {
    public struct State: Equatable, Sendable {
        /// Goes up by one for every chord heard, the same chord strummed again included.
        public var sequence = 0
        public var chord: Chord?
        public var time: Double = 0
        /// The notes (MIDI) clearly heard in that chord, lowest first: tells the shape apart
        /// from other shapes of the same chord.
        public var notes: [Int] = []
        /// Goes up when the same strum's name is refined (more strings rang in).
        public var revision = 0
        /// Set once the strum has rung for `lateTime`: `notes` were then told from overtones
        /// by how they faded, and `chord` is final for this strum.
        public var settled = false
        /// The lowest note was clear, with nothing faint below it: a slash chord can be trusted.
        /// A quiet low string (an open Gmaj9's G) can leave the next string looking like the bass.
        public var bassClear = false
        /// True once the chord was heard strummed (see `confirmStrum`); a chord named from one
        /// note and its harmonics, or from a melody ringing on, stays false. Bumps `revision`.
        public var strum = false
        /// Notes the detector heard for `sustainedFrames` readings in a row this strum, however
        /// faint. Evidence kept apart from `notes` and naming: a weak open string's 12th (open
        /// D3 under C3 shows only as A4) holds while a passing harmonic flickers.
        public var sustained: Set<Int> = []
        public init() {}
    }

    /// Of the last `window` readings, this many must name the same chord.
    public var agree = 4
    public var window = 6
    /// Readings during the strum itself (strings still being added) are skipped.
    public var settle = 0.08
    public var style: AccidentalStyle = .sharps
    public var lowestNote = 40
    /// Readings in a row a note needs to count in `State.sustained`.
    public var sustainedFrames = 5
    private var runs: [Int: Int] = [:]

    private let lock = NSLock()
    private var state = State()
    private var armed = true
    /// The chord's tones struck in this strum (see `confirmStrum`), the last readings, and how
    /// long after the chord is named its strings may still come in.
    private var struck: Set<Int> = []
    private var recentFrames: [PolyphonicFrame] = []
    public var strumTime = 0.6
    private var quietest: Float = .infinity
    private var recent: [String?] = []
    private var frames: [PolyphonicFrame] = []
    /// Readings pooled into one before naming, so a string that drops out of a single
    /// reading still counts and a faint overtone can be told from a played note.
    public var pool = 8
    /// How long after naming a chord its notes keep being refined.
    public var refineTime = 0.4
    private var shapeFrames: [PolyphonicFrame] = []
    /// How long after naming a chord to look again at which notes ring on. An overtone dies
    /// with its string; a played string rings on: a high E's F♯ is a twelfth above the A
    /// string's B, and only time tells them apart.
    public var lateTime = 0.6
    /// A note a twelfth or octave above a heard note counts as played if it keeps this many
    /// times more of its attack than that note does.
    public var outlast: Float = 1.3
    private var timed: [(Double, PolyphonicFrame)] = []
    private var track: [(Double, PolyphonicFrame)] = []
    private var lateDone = true
    private var earlyBassDone = true
    /// The bass the early check moved down to, kept through refine and the late step.
    private var heldBass: PitchClass?
    /// Nothing above the high E's 12th fret is added late: up there it's a harmonic.
    static let highest = 76
    /// A note left out at the attack, or heard only once the strum rings, must be this clear
    /// (relative to the loudest note then) to be added.
    static let newTone: Float = 0.3
    static let lateOnly: Float = 0.3
    /// The root must have been this clear at the attack: an overtone E read as Em isn't built on.
    static let rootFloor: Float = 0.3
    public var debug = false
    private var armedAt: Double = 0
    /// When each note started, to tell a strum's strings from notes still ringing.
    private var onsets = NoteOnsets()
    private var chords: [String: Chord] = [:]

    public init(enabled: Bool = true) { self.enabled = enabled }

    /// A strummed guitar rings with overtones (a D string's third harmonic is an A), which can
    /// tip a plain G into Gadd9. When a chord made of a subset of the top guess's tones, with the
    /// same root and bass, scores close behind, the simpler name is what was played.
    static let simplerMargin = 0.7

    /// A faint note a fifth above a clearly heard lower note is most likely that note's third
    /// harmonic (an open D string sounds an A), not a played string. Without a shape to check
    /// against, those are dropped; a played 9th or 7th rings far stronger.
    public static var faintFifth: Float = 0.25
    /// How much louder than the faint fifth its source note must be.
    public static var faintFifthSource: Float = 2

    /// Pitch classes heard only as faint notes a fifth above a clearly louder lower note.
    static func faintFifths(_ frame: PolyphonicFrame, sources: [PolyphonicFrame]) -> Set<PitchClass> {
        // Any reading in the window can show the source string: a fundamental often drops out
        // of single readings while its harmonic stays.
        let all = sources.flatMap(\.notes)
        var faint = Set<PitchClass>(), solid = Set<PitchClass>()
        for n in frame.notes {
            let overtone = n.strength < faintFifth && all.contains { m in
                m.midi < n.midi && m.strength >= faintFifthSource * n.strength && ((n.midi - m.midi) % 12 + 12) % 12 == 7
            }
            if overtone { faint.insert(n.pitchClass) } else { solid.insert(n.pitchClass) }
        }
        return faint.subtracting(solid)
    }

    /// The top guess, unless it only holds its name because of an overtone (then the chord
    /// without it) or a simpler name scores close behind.
    static func name(_ guesses: [ChordGuess], overtones: Set<PitchClass>, style: AccidentalStyle, pooled: PolyphonicFrame? = nil) -> Chord? {
        guard let top = guesses.first else { return nil }
        let extra = top.chord.pitchClasses.intersection(overtones)
        if !extra.isEmpty {
            let wanted = top.chord.pitchClasses.subtracting(extra)
            let root = top.chord.root.pitchClass
            if wanted.contains(root), let type = ChordType.all.first(where: { t in
                Set(t.intervals.map { root + $0.semitones }).union([top.chord.bassPitch]) == wanted
            }) {
                return Chord(root: root, type: type, style: style).withBass(top.chord.bassPitch == root ? nil : top.chord.bassPitch, style: style)
            }
        }
        return simplest(guesses, pooled: pooled)
    }

    /// A strummed chord's third is often the faintest note, and the recognizer can set it
    /// aside as the root's 5th harmonic, leaving a "5" chord. Improvise needs to know major
    /// from minor. Any trace of a minor third counts (no string of a major chord makes one),
    /// but a major third needs more, because the root's own 5th harmonic is one.
    public static var minorTrace: Float = 0.03
    public static var majorTrace: Float = 0.06
    public static var pooledMajorTrace: Float = 0.04

    /// The pooled frame skips one-off readings, so the attack's strong root harmonics (the
    /// 5th harmonic is a major third up) don't reach it; the raw average keeps a third that
    /// shows only now and then. A minor third may come from either, a major third needs both.
    static func withThird(_ chord: Chord?, pooled: PolyphonicFrame, frames: [PolyphonicFrame], style: AccidentalStyle) -> Chord? {
        guard let chord, chord.type.id == "5", !frames.isEmpty else { return chord }
        var raw = [Float](repeating: 0, count: 12)
        for f in frames {
            let top = f.notes.map(\.strength).max() ?? 1
            for (i, v) in f.pitchClassStrengths.enumerated() { raw[i] += v / max(top, 1e-6) / Float(frames.count) }
        }
        let pool = pooled.pitchClassStrengths
        let root = chord.root.pitchClass
        let m3 = (root + 3).value, M3 = (root + 4).value
        let minor = max(raw[m3], pool[m3])
        let major = min(raw[M3] / majorTrace, pool[M3] / pooledMajorTrace) * majorTrace
        let id: String
        if minor >= minorTrace && minor >= 0.3 * major { id = "m" }
        else if major >= majorTrace && major >= 2 * minor { id = "maj" }
        else { return chord }
        guard let type = ChordType.all.first(where: { $0.id == id }) else { return chord }
        let bass = chord.bassPitch
        return Chord(root: root, type: type, style: style).withBass(bass == root ? nil : bass, style: style)
    }

    /// A tone the simpler name leaves out must be this faint (pooled) to be dropped: a
    /// played 7th, like Gmaj9's F♯, rings well above an overtone.
    public static var droppableTone: Float = 0.2

    static func simplest(_ guesses: [ChordGuess], pooled: PolyphonicFrame? = nil) -> Chord? {
        guard let top = guesses.first else { return nil }
        let topTones = top.chord.pitchClasses
        let w = pooled?.pitchClassStrengths
        var best = top
        for g in guesses.dropFirst() where g.score >= top.score - simplerMargin
            && g.chord.root.pitchClass == top.chord.root.pitchClass && g.chord.bassPitch == top.chord.bassPitch {
            let tones = g.chord.pitchClasses
            guard tones.isStrictSubset(of: topTones), tones.count < best.chord.pitchClasses.count else { continue }
            if let w, topTones.subtracting(tones).contains(where: { w[$0.value] >= droppableTone }) { continue }
            best = g
        }
        return best.chord
    }

    public func read() -> State {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    private var enabled = false

    /// Turns following on or off; either way it starts fresh.
    public func setEnabled(_ on: Bool, lowestNote: Int? = nil) {
        lock.lock(); defer { lock.unlock() }
        enabled = on
        if let lowestNote { self.lowestNote = lowestNote }
        let sequence = state.sequence
        state = State(); state.sequence = sequence
        armed = true; armedAt = 0; quietest = .infinity; recent = []; frames = []; chords = [:]; timed = []; track = []; lateDone = true
        onsets.reset(); recentFrames = []; struck = []; runs = [:]
    }

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        state = State(); armed = true; armedAt = 0; quietest = .infinity; recent = []; frames = []; chords = [:]; timed = []; track = []; lateDone = true
        onsets.reset(); recentFrames = []; struck = []; runs = [:]
    }

    public func process(_ frame: PolyphonicFrame, time: Double) {
        lock.lock(); defer { lock.unlock() }
        guard enabled else { return }
        onsets.process(frame, time: time)
        let present = Set(frame.notes.map(\.midi))
        runs = runs.filter { present.contains($0.key) }
        for m in present { runs[m, default: 0] += 1 }
        recentFrames.append(frame); if recentFrames.count > 8 { recentFrames.removeFirst() }
        // A new strum: the level jumps well above the quietest point since the last chord.
        if !armed, state.chord != nil {
            let long = runs.filter { $0.value >= sustainedFrames }.keys
            if !long.allSatisfy(state.sustained.contains) { state.sustained.formUnion(long) }
        }
        if !armed {
            if frame.level > max(quietest * 2, 1e-4) {
                armed = true; recent = []; frames = []; armedAt = time; shapeFrames = []; timed = []; lateDone = true; struck = []
                runs = [:]
            } else {
                confirmStrum(time)
                if !lateDone {
                    track.append((time, frame))
                    // Most strums are followed by the next before lateTime: check the bass
                    // once sooner, when a passed-over low string has had time to steady.
                    if !earlyBassDone, time - state.time >= earlyBassTime {
                        earlyBassDone = true
                        if let current = state.chord, let lower = lowerBass(current, from: earlyBassTime - 0.15) {
                            heldBass = lower
                            state.chord = current.withBass(lower == current.root.pitchClass ? nil : lower, style: style)
                            state.revision += 1
                        }
                    }
                    if time - state.time >= lateTime { lateDone = true; lateRename() }
                }
                quietest = min(quietest, frame.level)
                // The last strings of a strum (the high ones on a downstroke) can ring out
                // after the chord is named: keep listening a moment so its notes are complete.
                if time - state.time <= refineTime, !shapeFrames.isEmpty {
                    shapeFrames.append(frame)
                    let window = Array(shapeFrames.suffix(pool * 2))
                    let pooled = Self.pooled(window)
                    let notes = Self.playedNotes(pooled)
                    if notes != state.notes { state.notes = notes; state.bassClear = Self.bassIsClear(pooled, notes: notes) }
                    // The name too: if the late strings add chord tones (G A D, then F♯ and B:
                    // Gsus2 becomes Gmaj9), the fuller name replaces it, same strum.
                    if let current = state.chord, shapeFrames.count % 3 == 0 {
                        let guesses = pooled.notes.count >= 3 ? ChordRecognizer.identify(pooled, style: style, limit: 6, lowestNote: lowestNote) : []
                        let overtones = Self.faintFifths(pooled, sources: window)
                        if let better = Self.withThird(Self.name(guesses, overtones: overtones, style: style, pooled: pooled), pooled: pooled, frames: window, style: style),
                           better.id != current.id,
                           better.root.pitchClass == current.root.pitchClass
                               ? better.pitchClasses.isStrictSuperset(of: current.pitchClasses) && fills(better, current)
                               : lateRoot(better, over: current, notes: notes) {
                            // A bass already moved down to a passed-over low string stays.
                            if let held = heldBass, better.pitchClasses.contains(held) {
                                state.chord = better.withBass(held == better.root.pitchClass ? nil : held, style: style)
                            } else {
                                state.chord = better
                            }
                            state.revision += 1
                        }
                    }
                }
            }
        }
        guard armed, time - armedAt >= settle else { return }
        frames.append(frame)
        if frames.count > pool { frames.removeFirst(frames.count - pool) }
        timed.append((time, frame))
        if timed.count > pool { timed.removeFirst(timed.count - pool) }
        guard frames.count >= pool / 2 else { return }
        let pooled = Self.pooled(frames)
        let overtones = Self.faintFifths(pooled, sources: frames)
        let guesses = pooled.notes.count >= 3 ? ChordRecognizer.identify(pooled, style: style, limit: 6, lowestNote: lowestNote) : []
        var guess = Self.withThird(Self.name(guesses, overtones: overtones, style: style, pooled: pooled), pooled: pooled, frames: frames, style: style)
        // A chord is two strings or more of its own tones, struck now: not one note with its
        // harmonics, nor a note played over one still ringing.
        if let g = guess, ChordRecognizer.chordStrings(frames, tones: g.pitchClasses) < 2 { guess = nil }
        if debug { print(String(format: "%.2f", time), pooled.notes.map { "\($0.midi):\(String(format: "%.2f", $0.strength))" }, guesses.prefix(3).map { "\($0.chord.symbol) \(String(format: "%.2f", $0.score))" }, overtones.map(\.value), guess?.symbol ?? "-") }
        if let guess { chords[guess.id] = guess }
        recent.append(guess?.id)
        if recent.count > window { recent.removeFirst(recent.count - window) }
        var counts: [String: Int] = [:]
        for id in recent.compactMap({ $0 }) { counts[id, default: 0] += 1 }
        guard let (id, n) = counts.max(by: { $0.value < $1.value }), n >= agree, let chord = chords[id] else { return }
        state.sequence += 1
        state.settled = false
        state.chord = chord
        state.time = time
        state.sustained = Set(runs.filter { $0.value >= sustainedFrames }.keys)
        state.notes = Self.playedNotes(Self.pooled(frames))
        state.bassClear = Self.bassIsClear(Self.pooled(frames), notes: state.notes)
        shapeFrames = frames
        struck = []
        state.strum = false
        confirmStrum(time)
        track = timed; timed = []; lateDone = false; earlyBassDone = false; heldBass = nil
        armed = false
        quietest = frame.level
        recent = []
        frames = []
        chords = [:]
    }

    /// A power chord grows into a fuller name only from a string struck in this strum: a 3rd
    /// that is an overtone of the root or 5th (or another string still ringing) keeps it a "5".
    private func fills(_ better: Chord, _ current: Chord, pcs: Set<PitchClass>? = nil) -> Bool {
        guard current.type.id == "5" else { return true }
        let added = (pcs ?? better.pitchClasses).subtracting(current.pitchClasses)
        let hit = Set(ChordRecognizer.struck(recentFrames, onsets: onsets, since: armedAt - ChordRecognizer.strumLead, tones: added).map { PitchClass($0) })
        return added.isSubset(of: hit)
    }

    /// A slow strum's last strings can hold the chord's root: B♭ D♭ G named B♭m6, then the
    /// high E♭ rings in and it's E♭7/B♭. Take the new root only if the bass stays and every
    /// added tone is a string struck in this strum, not an overtone or a note left ringing.
    private func lateRoot(_ better: Chord, over current: Chord, notes: [Int]) -> Bool {
        // The bass stays, every note heard is in the new name, and the new name's own tones
        // (here the E♭) came from strings struck in this strum.
        let heard = Set(notes.map { PitchClass($0) })
        guard better.bassPitch == current.bassPitch, heard.isSubset(of: better.pitchClasses),
              better.pitchClasses.isSubset(of: heard) else { return false }
        let added = better.pitchClasses.subtracting(current.pitchClasses)
        // One or two strings came in late; more is another chord, not this strum filling in.
        guard added.count <= 2 else { return false }
        let hit = Set(ChordRecognizer.struck(recentFrames, onsets: onsets, since: armedAt - ChordRecognizer.strumLead, tones: added).map { PitchClass($0) })
        return added.isSubset(of: hit)
    }

    /// Whether the chord named was strummed: three of its tones or more struck together on
    /// separate strings (a power chord: root and 5th), not one note with its harmonics or a
    /// melody's notes ringing on. Strings can come in a little after the name; keep looking.
    private func confirmStrum(_ time: Double) {
        guard !state.strum, let chord = state.chord, time - state.time <= strumTime else { return }
        struck.formUnion(ChordRecognizer.struck(recentFrames, onsets: onsets, since: armedAt - ChordRecognizer.strumLead, tones: chord.pitchClasses))
        struck.formUnion(ChordRecognizer.ringingThird(recentFrames, chord: chord, struck: struck))
        let heard = Set(state.notes.map { PitchClass($0) })
        guard let heardAs = ChordRecognizer.confirmed(chord, struck: struck, style: style, otherTonesHeard: chord.pitchClasses.isSubset(of: heard)) else { return }
        // Only its root and 5th were struck (the 3rd named was an overtone or a string left
        // ringing): it's that power chord.
        if heardAs.type.id == "5", chord.type.id != "5" { state.chord = heardAs }
        state.strum = true
        state.revision += 1
    }

    /// Once the strum has rung a while: the notes that were played, told from overtones by how
    /// they fade, and the chord's fuller name if they add tones to it (the same root and bass).
    private func lateRename() {
        defer { track = [] }
        guard var current = state.chord else { return }
        state.settled = true
        if heldBass == nil, let lower = lowerBass(current, from: lateTime - 0.15) {
            current = current.withBass(lower == current.root.pitchClass ? nil : lower, style: style)
            state.chord = current
            state.revision += 1
        }
        let root = current.root.pitchClass, bass = current.bassPitch
        guard let notes = Self.lateNotes(track, named: state.notes, root: root, announced: state.time, lateTime: lateTime, outlast: outlast),
              let low = notes.first, PitchClass(low) == bass else { return }
        let pcs = Set(notes.map { PitchClass($0) })
        // lateNotes has told played strings from overtones by how they fade, so a tone it kept
        // fills the chord out even when the attack's onset check didn't count it.
        guard pcs.isStrictSuperset(of: current.pitchClasses) else { return }
        // A power chord over its 5th (G♯ over D♯) with the 5th's own 5th ringing on as a string
        // (A♯) is a sus4 on the bass: D♯sus4, not G♯sus2/D♯. C5/G's D fades with the G: no sus.
        let better: Chord
        if current.type.id == "5", bass != root,
           let sus = ChordType.all.first(where: { t in t.id == "sus4" && Set(t.intervals.map { bass + $0.semitones }) == pcs }) {
            better = Chord(root: bass, type: sus, style: style)
        } else {
            guard let type = ChordType.all.first(where: { t in Set(t.intervals.map { root + $0.semitones }).union([bass]) == pcs }) else { return }
            better = Chord(root: root, type: type, style: style).withBass(bass == root ? nil : bass, style: style)
        }
        guard better.id != current.id else { return }
        state.chord = better
        state.notes = notes
        state.revision += 1
    }

    /// A faint low string the naming passed over. The chord was named over the lowest note
    /// clear enough to count (Dmaj7/C♯), but a chord tone below it, struck in this strum,
    /// that holds or grows as the strum rings (D3 .10 then .26) is the string really lowest.
    private func lowerBass(_ chord: Chord, from: Double) -> PitchClass? {
        guard let low = state.notes.first else { return nil }
        func mean(_ fs: ArraySlice<(Double, PolyphonicFrame)>, _ m: Int) -> Float {
            fs.isEmpty ? 0 : fs.reduce(0) { $0 + ($1.1.notes.first { $0.midi == m }?.strength ?? 0) } / Float(fs.count)
        }
        let attack = track.filter { $0.0 <= state.time + 0.1 }[...]
        let late = track.filter { $0.0 >= state.time + from }[...]
        guard !late.isEmpty else { return nil }
        let pcs = chord.pitchClasses
        let candidates = Set(late.flatMap { $0.1.notes.map(\.midi) }).filter { m in
            m < low && m >= lowestNote && pcs.contains(PitchClass(m)) && PitchClass(m) != chord.bassPitch
        }
        let best = candidates.filter { m in
            let l = mean(late, m)
            return l >= Self.lowerBassFloor && l >= mean(attack, m)
                && (onsets.started[m].map { $0 >= armedAt - ChordRecognizer.strumLead } ?? false)
        }
        .min()
        return best.map { PitchClass($0) }
    }

    /// When, after naming, the bass is first checked for a passed-over low string.
    public var earlyBassTime = 0.3

    /// How strong, on average once the strum rings, a low string passed over at naming must be.
    public static var lowerBassFloor: Float = 0.12

    /// The notes named at the attack, settled by how each one fades. A note an octave or a
    /// twelfth above a clear lower note is that string's harmonic if it fades with it, and a
    /// played string if it rings on (a high E's F♯ over the A string's B). A note that only
    /// shows once the strum rings is a string that came in late, unless a louder note below
    /// accounts for it. Nil when the chord's root was faint at the attack.
    static func lateNotes(_ track: [(Double, PolyphonicFrame)], named: [Int], root: PitchClass, announced: Double, lateTime: Double, outlast: Float) -> [Int]? {
        func amps(_ fs: [(Double, PolyphonicFrame)]) -> [Int: Float] {
            var sum: [Int: Float] = [:]
            for (_, f) in fs { for n in f.notes { sum[n.midi, default: 0] += n.strength * f.level } }
            let count = Float(max(fs.count, 1))
            return sum.mapValues { $0 / count }
        }
        let attack = amps(track.filter { $0.0 <= announced + 0.1 })
        let late = amps(track.filter { $0.0 >= announced + lateTime - 0.15 })
        guard let aTop = attack.values.max(), aTop > 0, let lTop = late.values.max(), lTop > 0 else { return named }
        func a(_ m: Int) -> Float { (attack[m] ?? 0) / aTop }
        func l(_ m: Int) -> Float { (late[m] ?? 0) / lTop }
        func kept(_ m: Int) -> Float { l(m) / max(a(m), 1e-6) }
        guard attack.keys.contains(where: { PitchClass($0) == root && a($0) >= rootFloor }) else { return nil }
        let harmonics = [12, 19, 24, 28, 31]
        let solid = Set(attack.keys.filter { a($0) >= 0.15 })
        let ringing = Set(late.keys.filter { l($0) >= 0.15 })
        let named = Set(named)
        let heard = solid.union(ringing)
        return named.union(heard).filter { $0 <= highest }.filter { n in
            if solid.contains(n) {
                if !named.contains(n) && max(a(n), l(n)) < newTone { return false }
                let sources = heard.filter { m in m < n && harmonics.contains(n - m) }
                return sources.allSatisfy { kept(n) >= outlast * kept($0) }
            }
            if named.contains(n) { return true }
            return l(n) >= lateOnly && !heard.contains { m in m < n && harmonics.contains(n - m) && l(m) >= l(n) }
        }
        .sorted()
    }

    /// The lowest played note is strong (at least 0.3) and nothing lower shows above 0.1.
    static func bassIsClear(_ frame: PolyphonicFrame, notes: [Int]) -> Bool {
        guard let low = notes.first, let bass = frame.notes.first(where: { $0.midi == low }), bass.strength >= 0.3 else { return false }
        return !frame.notes.contains { $0.midi < low && $0.strength > 0.1 }
    }

    /// Notes that were most likely played: clear enough, and not a faint octave or twelfth
    /// above another note heard (a string's own 2nd, 3rd or 4th harmonic).
    static func playedNotes(_ frame: PolyphonicFrame) -> [Int] {
        let clear = frame.notes.filter { $0.strength >= 0.15 }
        return clear.filter { n in
            n.strength >= 0.4 || !clear.contains { m in m.midi < n.midi && [12, 19, 24].contains(n.midi - m.midi) }
        }
        .map(\.midi).sorted()
    }

    /// One reading from several: each note's strength is its average over the readings
    /// (0 where it was missing), and notes heard in under a quarter of them are left out.
    static func pooled(_ frames: [PolyphonicFrame]) -> PolyphonicFrame {
        var sum: [Int: (Float, Int, Double, Double)] = [:]
        for f in frames {
            for n in f.notes {
                var e = sum[n.midi] ?? (0, 0, 0, 0)
                e.0 += n.strength; e.1 += 1; e.2 += n.frequency; e.3 += n.cents
                sum[n.midi] = e
            }
        }
        let count = Float(frames.count)
        var notes: [DetectedNote] = []
        for (midi, e) in sum where Float(e.1) >= count / 4 {
            var n = frames.lazy.flatMap(\.notes).first { $0.midi == midi }!
            n.strength = e.0 / count
            n.frequency = e.2 / Double(e.1)
            n.cents = e.3 / Double(e.1)
            notes.append(n)
        }
        let top = notes.map(\.strength).max() ?? 1
        for i in notes.indices { notes[i].strength /= top }
        notes.sort { $0.midi < $1.midi }
        return PolyphonicFrame(notes: notes, level: frames.last?.level ?? 0, onset: 0)
    }
}
