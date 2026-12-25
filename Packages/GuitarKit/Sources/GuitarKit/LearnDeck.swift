import Foundation

/// Picks the next chord for Learn mode from every chord type, mixed by a Basic ↔ Advanced level.
///
/// - Level 0 is nearly all basic chords (mostly major and minor) on open-chord-friendly roots.
/// - Level 1 leans on advanced and exotic types, any root, and adds inversions and slash chords.
/// - Anything in between blends the tiers smoothly, so every chord type can still turn up.
public struct LearnDeck: Sendable {
    /// 0 = basic, 1 = advanced.
    public var level: Double
    public var style: AccidentalStyle
    private var rng: SplitMix

    public init(level: Double, style: AccidentalStyle = .sharps, seed: UInt64 = UInt64.random(in: 0...UInt64.max)) {
        self.level = min(max(level, 0), 1)
        self.style = style
        rng = SplitMix(seed: seed)
    }

    /// How likely each tier is at a level (they sum to 1).
    public static func tierWeights(level: Double) -> [ChordTier: Double] {
        let centre = 3 * min(max(level, 0), 1)
        var w: [ChordTier: Double] = [:]
        for tier in ChordTier.allCases {
            let d = Double(tier.rawValue - 1) - centre
            w[tier] = exp(-d * d / (2 * 0.55 * 0.55))
        }
        let total = w.values.reduce(0, +)
        return w.mapValues { $0 / total }
    }

    /// Share of chords given an inversion or slash bass at a level.
    public static func slashShare(level: Double) -> Double { 0.35 * max(0, (level - 0.5) / 0.5) }

    /// The next chord, never the same as `previous`.
    public mutating func next(after previous: Chord? = nil) -> Chord {
        for _ in 0..<20 {
            let chord = draw()
            if chord.id != previous?.id { return chord }
        }
        return draw()
    }

    private mutating func draw() -> Chord {
        // Tier, then type within the tier.
        let tierWeights = Self.tierWeights(level: level)
        let tier = pick(ChordTier.allCases.map { ($0, tierWeights[$0] ?? 0) })
        let types = ChordType.all.filter { $0.tier == tier }
        let type = pick(types.map { t in
            // At the basic end, plain major and minor come up most.
            let common = ["maj", "m"].contains(t.id) ? 1 + 2 * (1 - level) : 1
            return (t, common)
        })
        // Roots: open-chord keys first while learning the basics.
        let friendly: [Int: Double] = [0: 3, 2: 3, 4: 3, 7: 3, 9: 3, 5: 2, 11: 2]
        let openBias = max(0, 1 - level / 0.5)
        let root = PitchClass(pick((0..<12).map { ($0, 1 + ((friendly[$0] ?? 1) - 1) * openBias) }))
        var chord = Chord(root: root, type: type, style: style)
        // Inversions and slash chords at the advanced end.
        if type.intervals.count <= 4, rng.unit() < Self.slashShare(level: level) {
            let others = chord.notes.map(\.pitchClass).filter { $0 != root }
            if !others.isEmpty {
                chord = chord.withBass(others[Int(rng.unit() * Double(others.count)) % others.count], style: style)
            }
        }
        return chord
    }

    /// Which voicing to show: the easiest at the basic end, one of the first few later on.
    public mutating func voicingIndex(count: Int) -> Int {
        guard count > 1 else { return 0 }
        let choices = min(count, 1 + Int(level * 4))
        return Int(rng.unit() * Double(choices)) % choices
    }

    /// Which voicing to show, from voicings sorted easiest first. At the basic end, the easiest
    /// shape near the nut; further up, shapes from all over the neck (open, 5th, 9th and 12th
    /// position), each region's easier shapes first.
    public mutating func voicingIndex(for voicings: [Voicing]) -> Int {
        guard voicings.count > 1 else { return 0 }
        func region(_ v: Voicing) -> Int { min(3, max(0, v.baseFret - 1) / 4) }
        var byRegion: [Int: [Int]] = [:]
        for (i, v) in voicings.enumerated() { byRegion[region(v), default: []].append(i) }
        // Higher up the neck gets likelier as the slider moves; at Advanced every region is even.
        let spread = 3.0 * (1 - level)
        let regions = byRegion.keys.sorted().map { ($0, exp(-Double($0) * spread)) }
        let chosen = byRegion[pick(regions)] ?? [0]
        let choices = min(chosen.count, 1 + Int(level * 3))
        return chosen[Int(rng.unit() * Double(choices)) % choices]
    }

    private mutating func pick<T>(_ weighted: [(T, Double)]) -> T {
        let total = weighted.reduce(0) { $0 + $1.1 }
        var x = rng.unit() * total
        for (item, w) in weighted {
            x -= w
            if x < 0 { return item }
        }
        return weighted[weighted.count - 1].0
    }
}

/// Follows the live chord frames against the chord the player was asked for. The analysis
/// thread feeds frames; the screen reads the latest state. Thread-safe.
public final class ChordTargetTracker: @unchecked Sendable {
    public struct State: Equatable, Sendable {
        /// Changes with every new target, so the screen can tell states apart.
        public var generation = 0
        public var target: Chord?
        /// Chord tones heard recently (played notes, not overtones).
        public var heard: Set<PitchClass> = []
        /// Required chord tones not heard.
        public var missing: Set<PitchClass> = []
        /// Wrong notes heard.
        public var extra: Set<PitchClass> = []
        public var bassMatches = true
        /// True once the chord has been played correctly; stays true until the next target.
        public var matched = false
        /// Seconds from when listening started to the correct chord.
        public var secondsToMatch: Double?
        /// True while something is sounding.
        public var playing = false

        public init() {}
    }

    /// Frames the chord must check out on in a row (≈ 23 ms each). Five rides out the brief
    /// moments where a string's overtone looks like an extra 7th.
    public var requiredFrames = 5
    /// Frames (≈ 23 ms each) over which flickering chord tones are pooled; see `ChordMatcher.windowFrames`.
    public var windowFrames = 16
    /// Ignore this long after a new target, so the previous chord ringing on can't count.
    public var holdoff = 0.3

    private let lock = NSLock()
    private var state = State()
    private var matcher: ChordMatcher?
    private var lowestNote = 40
    private var startTime: Double?
    private var lastHeard: [Int: Double] = [:]
    private var lastProblem: (missing: Set<PitchClass>, extra: Set<PitchClass>, bass: Bool, time: Double)?
    /// Quietest level since listening started, and whether a new strum has been heard since.
    /// A chord left ringing from before only fades, so it can never be accepted for the next one.
    private var quietest: Float = .infinity
    private var armed = false
    /// The last few frames: a chord needs two strings or more heard over them.
    private var recentFrames: [PolyphonicFrame] = []
    private var onsets: NoteOnsets = {
        var o = NoteOnsets()
        // Strummed again while its strings still ring, a note rises far less than from silence.
        // The target is known here, so a smaller rise than chord naming needs is enough.
        o.rise = 1.3
        return o
    }()
    /// When the latest strum began: the level jumped well above its low point since the last one.
    private var strumAt = -Double.infinity
    private var lowSinceStrum: Float = .infinity
    /// The target's tones struck so far in the latest strum (strings come in over a few readings).
    private var struck: Set<Int> = []

    public init() {}

    /// Starts listening for a chord (nil stops). Returns the new generation.
    @discardableResult
    public func setTarget(_ chord: Chord?, shape: [Int] = [], lowestNote: Int) -> Int {
        lock.lock(); defer { lock.unlock() }
        self.lowestNote = lowestNote
        matcher = chord.map {
            var m = ChordMatcher(target: $0, lowestNote: lowestNote, requiredFrames: requiredFrames)
            m.shape = shape
            m.windowFrames = windowFrames
            return m
        }
        startTime = nil
        lastHeard = [:]
        lastProblem = nil
        quietest = .infinity
        armed = false
        recentFrames = []
        struck = []
        var fresh = State()
        fresh.generation = state.generation + 1
        fresh.target = chord
        fresh.missing = chord?.requiredPitchClasses ?? []
        state = fresh
        return state.generation
    }

    /// Sets the shape shown for the current target once it is known, without starting over.
    public func setShape(_ shape: [Int]) {
        lock.lock(); defer { lock.unlock() }
        matcher?.shape = shape
    }

    public func read() -> State {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    /// Feeds one chord frame. `time` is the stream time in seconds. Call from the analysis thread.
    public func process(_ frame: PolyphonicFrame, time: Double) {
        lock.lock(); defer { lock.unlock() }
        guard var matcher, let chord = state.target else { return }
        if startTime == nil { startTime = time }
        let start = startTime ?? time
        state.playing = !frame.notes.isEmpty
        guard !state.matched else { return }
        onsets.process(frame, time: time)
        // Through the strum's own attack the level climbs on: its peak is the mark for the next one.
        if time - strumAt < 0.3 { lowSinceStrum = max(lowSinceStrum, frame.level) }
        else if frame.level > max(lowSinceStrum * 2, 1e-4) { strumAt = time; lowSinceStrum = frame.level; struck = [] }
        else { lowSinceStrum = min(lowSinceStrum, frame.level) }
        guard time - start >= holdoff else { return }

        // Arm on a new strum: the level jumps well above the quietest point so far.
        if !armed {
            if frame.level > max(quietest * 2, 1e-4) { armed = true; recentFrames = [] } else { quietest = min(quietest, frame.level) }
        }
        var hit = matcher.process(frame)
        if !armed { hit = false }
        recentFrames.append(frame)
        if recentFrames.count > 8 { recentFrames.removeFirst(recentFrames.count - 8) }
        // One note and its harmonics (an E string's B and G♯ above it) is not a chord, even
        // when the target's tones are all in them (E5, Esus4).
        if hit, ChordRecognizer.chordStrings(recentFrames, tones: chord.pitchClasses) < 2 { hit = false }
        // Three of its tones struck together (a power chord: root and 5th), in the latest strum.
        struck.formUnion(ChordRecognizer.struck(recentFrames, onsets: onsets, since: strumAt - ChordRecognizer.strumLead, tones: chord.pitchClasses))
        struck.formUnion(ChordRecognizer.heardAsTwelfth(recentFrames, onsets: onsets, since: strumAt - ChordRecognizer.strumLead, chord: chord, shape: matcher.shape))
        if hit, ChordRecognizer.confirmed(chord, struck: struck, otherTonesHeard: matcher.lastCheck?.missing.isEmpty ?? false)?.id != chord.id { hit = false }
        self.matcher = matcher
        // Remember chord tones heard over the last quarter second, so the display doesn't flicker.
        let present = ChordRecognizer.evidence(frame, tones: chord.pitchClasses, lowestNote: lowestNote)
        for pc in present.keys where chord.pitchClasses.contains(pc) { lastHeard[pc.value] = time }
        if let check = matcher.lastCheck, !frame.notes.isEmpty {
            // Chord tones the shape-aware check counts as played light up too.
            for pc in chord.requiredPitchClasses where !check.missing.contains(pc) { lastHeard[pc.value] = time }
        }
        state.heard = Set(lastHeard.filter { time - $0.value < 0.25 }.keys.map(PitchClass.init))
        if let check = matcher.lastCheck, !frame.notes.isEmpty {
            // Only show a problem that lasts a few frames, not the smear of a strum.
            if let last = lastProblem, last.missing == check.missing, last.extra == check.extra, last.bass == check.bassMatches {
                if time - last.time > 0.08 {
                    state.missing = check.missing
                    state.extra = check.extra
                    state.bassMatches = check.bassMatches
                }
            } else {
                lastProblem = (check.missing, check.extra, check.bassMatches, time)
            }
        }
        if hit {
            state.matched = true
            state.missing = []
            state.extra = []
            state.bassMatches = true
            state.heard = chord.pitchClasses
            state.secondsToMatch = time - start
        }
    }
}

extension ChordRecognizer {
    /// Strings of the shape heard only as their 3rd partial, a 12th up. A quieter string a
    /// whole tone above a louder one (open D3 over C3 in Gsus4 3-3-0-0-1-3) can't be told
    /// apart from it at its fundamental, and its even partials belong to a lower string (D3's
    /// 2nd is G2's 3rd), so all that shows of it is A4. The shape's string counts as struck
    /// when its 12th was struck in this strum, isn't heard as a note itself, and the 12th is
    /// no tone of the chord nor in the shape: a real C5/G (no D, no A4) stays C5/G.
    public static func heardAsTwelfth(_ frames: [PolyphonicFrame], onsets: NoteOnsets, since: Double, chord: Chord, shape: [Int]) -> [Int] {
        guard !shape.isEmpty, !frames.isEmpty else { return [] }
        let tones = chord.pitchClasses
        let heard = Set(frames.flatMap(\.notes).filter { $0.strength >= 0.1 }.map(\.midi))
        return shape.filter { s in
            let twelfth = s + 19
            guard tones.contains(PitchClass(s)), !heard.contains(s), !shape.contains(twelfth), !tones.contains(PitchClass(twelfth)) else { return false }
            // The 12th must be explained by no other string of the shape (an octave, 12th or
            // two octaves under it).
            guard !shape.contains(where: { m in m != s && m < twelfth && [12, 19, 24, 28, 31].contains(twelfth - m) }) else { return false }
            return !struck(frames, onsets: onsets, since: since, tones: [PitchClass(twelfth)]).filter { $0 == twelfth }.isEmpty
        }
    }
}
