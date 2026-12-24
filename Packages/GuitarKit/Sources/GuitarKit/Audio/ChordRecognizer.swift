import Foundation

/// How a played frame compares with a chord the player was asked for.
public struct ChordCheck: Sendable, Equatable {
    /// Required chord tones that were not heard.
    public var missing: Set<PitchClass>
    /// Clearly heard notes that don't belong to the chord.
    public var extra: Set<PitchClass>
    /// False when the chord asks for a bass note (an inversion or slash chord) and the
    /// lowest note heard is a different one.
    public var bassMatches: Bool
    /// Shape check only: a note was heard down on the low strings that the shape doesn't play.
    /// Nothing else can ring there (overtones always land higher), so it's a wrong string.
    public var strayLowNote = false
    /// Shape check only: notes outside the chord heard even faintly, on a pitch no string of
    /// the shape explains. One frame proves nothing; ringing through most of a strum does.
    public var faintExtra: Set<PitchClass> = []
    /// Shape check only: clear notes outside the chord that only an overtone of the shape
    /// explains, with the strings that could make them. They count as wrong when none of those
    /// strings is actually heard (an F♯4 is a B2's 12th only if there is a B2).
    public var overtoneOnly: [PitchClass: Set<Int>] = [:]
    /// Shape check only: the shape's strings heard on their own pitch.
    public var stringsHeard: Set<Int> = []

    public var isMatch: Bool { missing.isEmpty && extra.isEmpty && bassMatches }
}

/// A chord name suggested for what was heard.
public struct ChordGuess: Sendable, Equatable {
    public var chord: Chord
    public var score: Double
}

/// Turns detected notes into chord names, or checks them against an expected chord.
public enum ChordRecognizer {
    /// Strength a pitch class needs to count as present.
    public static let presence: Float = 0.1
    /// Strength a wrong note needs before it counts against a match.
    public static let wrongNote: Float = 0.3

    /// Pitch classes heard in a frame, with their strengths.
    public static func heard(_ frame: PolyphonicFrame) -> [PitchClass: Float] {
        var result: [PitchClass: Float] = [:]
        for (i, w) in frame.pitchClassStrengths.enumerated() where w >= presence {
            result[PitchClass(i)] = w
        }
        return result
    }

    /// The strings a frame hears: clear notes (up to the high E's 12th fret) that aren't a
    /// harmonic of a lower clear note. A single picked note is one string however many of its
    /// harmonics show (C3 brings C4, G4, C5, E5, B♭5...), so it is never a chord.
    public static func strings(_ frame: PolyphonicFrame, floor: Float = 0.15, highest: Int = 76) -> [Int] {
        let clear = frame.notes.filter { $0.strength >= floor }.map(\.midi).sorted()
        // The 2nd to 16th harmonics, to the nearest semitone (the high ones either side, as a
        // stiff string's harmonics run sharp).
        let harmonics: Set<Int> = [12, 19, 24, 28, 31, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48]
        return clear.filter { n in n <= highest && !clear.contains { m in m < n && harmonics.contains(n - m) } }
    }

    /// Chord tones (of `tones`) heard on separate strings over the pooled frames. Under two,
    /// it's one note: never a chord.
    public static func chordStrings(_ frames: [PolyphonicFrame], tones: Set<PitchClass>) -> Int {
        Set(countedStrings(frames, tones: tones).map { $0 % 12 }).count
    }

    /// The notes behind `chordStrings`.
    static func countedStrings(_ frames: [PolyphonicFrame], tones: Set<PitchClass>) -> [Int] {
        guard !frames.isEmpty else { return [] }
        let pooled = ChordFollower.pooled(frames)
        let strength = Dictionary(pooled.notes.map { ($0.midi, $0.strength) }, uniquingKeysWith: max)
        let fresh = strings(pooled).filter { tones.contains(PitchClass($0)) }
            .sorted { (strength[$0] ?? 0) > (strength[$1] ?? 0) }
        // A faint string a 4th, 5th or octave from a louder one can be that string's echo: an
        // open string ringing along with a note that shares a harmonic with it (A4 sets the low
        // E humming, D4 the A string). It counts only if it's clearly played.
        var counted: [Int] = []
        for n in fresh {
            let faint = (strength[n] ?? 0) < sympathetic
            if faint, counted.contains(where: { [0, 5, 7].contains(abs(n - $0) % 12) }) { continue }
            counted.append(n)
        }
        return counted
    }
    /// Below this strength, a string a 4th, 5th or octave from a louder one may be its echo.
    public static var sympathetic: Float = 0.3

    /// Distinct pitch classes among `strings`: under two is one note (or its octaves), not a chord.
    public static func stringCount(_ frame: PolyphonicFrame) -> Int {
        Set(strings(frame).map { $0 % 12 }).count
    }

    /// Semitones from a string to its 3rd, 5th, 6th, 7th, 9th, 10th, 11th and 13th harmonics.
    static let harmonicOffsets = [19, 28, 31, 33, 34, 38, 40, 41, 42, 44]
    /// Strength above which a note counts even if it could be a harmonic.
    public static let clearNote: Float = 0.85

    /// How strongly each pitch class was heard as a played note rather than as a harmonic of
    /// one of the given chord tones. A string's 7th harmonic sounds two octaves and a minor
    /// 7th up, so a loud E string alone would otherwise "play" a D; such notes only count
    /// when they're clearly louder than a harmonic.
    /// - Parameter lowestNote: MIDI note of the lowest open string; harmonics can only come
    ///   from notes the guitar can actually play.
    ///   - lenient: also treat weak notes a 12th or 19th above any chord tone as harmonics,
    ///     even when that string was missed. Used when looking for wrong notes, so a
    ///     string's own overtones are never held against the player.
    public static func evidence(_ frame: PolyphonicFrame, tones: Set<PitchClass>, lowestNote: Int = 40,
                                lenient: Bool = false) -> [PitchClass: Float] {
        var result: [PitchClass: Float] = [:]
        let sounding = Set(frame.notes.map(\.midi))
        for note in frame.notes where note.strength >= presence {
            // The 7th harmonic sits about 30 cents flat of the note it imitates, so a flat
            // note in that spot is a harmonic however loud it is.
            let seventh = note.cents < -14 && [33, 34].contains { offset in
                let source = note.midi - offset
                return source >= lowestNote && tones.contains(PitchClass(source))
            }
            if seventh { continue }
            let harmonic = harmonicOffsets.contains { offset in
                let source = note.midi - offset
                guard source >= lowestNote && tones.contains(PitchClass(source)) else { return false }
                // The 3rd and 6th harmonics (a 12th and a 19th up) are strong enough to show
                // even when their string was missed in this frame.
                return sounding.contains(source) || (lenient && (offset == 19 || offset == 31) && note.strength < 0.5)
            }
            guard !harmonic || note.strength >= clearNote else { continue }
            result[note.pitchClass] = max(result[note.pitchClass] ?? 0, note.strength)
        }
        return result
    }

    /// Checks a frame against the chord the player should be playing.
    public static func check(_ frame: PolyphonicFrame, against chord: Chord, lowestNote: Int = 40) -> ChordCheck {
        let allowed = chord.pitchClasses
        let present = evidence(frame, tones: allowed, lowestNote: lowestNote)
        var missing = chord.requiredPitchClasses.subtracting(present.keys)
        // A fifth that sits a 12th above a lower chord tone is buried under that string's own
        // 3rd harmonic and often can't be told apart from it. Don't fail a chord for it.
        let rootHeard = present[chord.root.pitchClass] != nil
        let fifth = chord.root.pitchClass + 7
        if rootHeard && missing.contains(fifth) && chord.type.intervals.contains(where: { $0.semitones % 12 == 7 }) {
            missing.remove(fifth)
        }
        let suspicious = evidence(frame, tones: allowed, lowestNote: lowestNote, lenient: true)
        let extra = Set(suspicious.filter { $0.value >= wrongNote && !allowed.contains($0.key) }.keys)
        var bassMatches = true
        if chord.bass != nil {
            bassMatches = frame.bass?.pitchClass == chord.bassPitch
        }
        return ChordCheck(missing: missing, extra: extra, bassMatches: bassMatches)
    }

    /// Checks a frame against a chord played in a known shape (the MIDI notes of the strings
    /// the player was shown). Stricter than it is kind:
    /// - The only notes excused as "not wrong" are the 3rd to 10th overtones of the strings in
    ///   the shape (an open A string really does ring an E and a C♯ above it).
    /// - Every chord tone must still be heard: on its own string (or that string's octave
    ///   overtones), or as a note that isn't just another string's overtone.
    public static func check(_ frame: PolyphonicFrame, against chord: Chord, shape: [Int], lowestNote: Int = 40) -> ChordCheck {
        var result = check(frame, against: chord, lowestNote: lowestNote)
        guard !shape.isEmpty else { return result }
        let overtones = Set(shape.flatMap { n in shapeOvertones.map { n + $0 } })
        result.extra = result.extra.filter { pc in
            frame.notes.contains { $0.pitchClass == pc && $0.strength >= wrongNote && !overtones.contains($0.midi) }
        }
        result.missing = chord.requiredPitchClasses.filter { pc in
            let strings = shape.filter { PitchClass($0) == pc }
            let heard = frame.notes.contains { n in
                guard n.pitchClass == pc else { return false }
                // Its own string, or that string's octave when no other string's overtone lands there.
                let ownString = strings.contains { n.midi == $0 || (n.midi == $0 + 12 && !overtones.contains(n.midi)) }
                return ownString || (n.strength >= presence && !overtones.contains(n.midi)) || n.strength >= clearNote
            }
            return !heard
        }
        let tones = chord.pitchClasses
        result.faintExtra = Set(frame.notes.filter { n in
            n.strength >= presence && !tones.contains(n.pitchClass) && !overtones.contains(n.midi)
                && !shape.contains { n.midi == $0 + 12 || n.midi == $0 + 24 || abs(n.midi - $0) == 1 }
        }.map(\.pitchClass))
        for n in frame.notes where n.strength >= wrongNote && !tones.contains(n.pitchClass) && overtones.contains(n.midi)
            && !shape.contains(where: { n.midi == $0 + 12 || n.midi == $0 + 24 || abs(n.midi - $0) == 1 }) {
            let sources = Set(shape.filter { s in shapeOvertones.contains(n.midi - s) })
            result.overtoneOnly[n.pitchClass, default: []].formUnion(sources)
        }
        let sounding = Set(frame.notes.filter { $0.strength >= presence }.map(\.midi))
        // Its own pitch only: B3 ringing doesn't prove there's a B2 making an F♯4.
        result.stringsHeard = Set(shape.filter { sounding.contains($0) })
        // A semitone off a shape note is the detector smearing between neighbours, not a string.
        // A chord tone below the whole shape (an open low E left ringing under an A) is harmless;
        // one in among the shape's strings is a string played wrong.
        let bottom = shape.min() ?? 0
        result.strayLowNote = frame.notes.contains { n in
            n.strength >= presence && n.midi < lowestNote + 12 && !(n.midi < bottom && tones.contains(n.pitchClass))
                && !shape.contains { abs($0 - n.midi) <= 1 }
        }
        // Keep the plain check's allowance for a fifth buried under the root's own 12th.
        let fifth = chord.root.pitchClass + 7
        if result.missing.contains(fifth), !result.missing.contains(chord.root.pitchClass),
           chord.type.intervals.contains(where: { $0.semitones % 12 == 7 }) {
            result.missing.remove(fifth)
        }
        return result
    }

    /// Semitones from a string to its 3rd, 5th, 6th, 7th, 9th and 10th overtones.
    static let shapeOvertones = [19, 28, 31, 34, 38, 40]

    /// Names what was heard, best first. Inversions and slash basses are included. Each
    /// candidate is judged the way `check` judges a target, so a string's overtones don't
    /// turn a plain chord into a 9th or 11th.
    public static func identify(_ frame: PolyphonicFrame, style: AccidentalStyle = .sharps, limit: Int = 5,
                                types: [ChordType] = ChordType.all, lowestNote: Int = 40) -> [ChordGuess] {
        let heardAll = heard(frame)
        guard heardAll.count >= 2, stringCount(frame) >= 2 else { return [] }
        let bass = frame.bass?.pitchClass
        var guesses: [ChordGuess] = []
        for rootValue in 0..<12 {
            let root = PitchClass(rootValue)
            guard heardAll[root] != nil else { continue }
            for type in types {
                let tones = Set(type.intervals.map { root + $0.semitones })
                let required = Set(type.requiredIntervals.map { root + $0.semitones })
                let present = evidence(frame, tones: tones, lowestNote: lowestNote)
                guard required.isSubset(of: present.keys) else { continue }
                let suspicious = evidence(frame, tones: tones, lowestNote: lowestNote, lenient: true)
                var score = 0.0
                // Summed in pitch order: a dictionary's order changes from launch to launch,
                // and so would the last bits of the sum, flipping near ties.
                for (pc, w) in present.sorted(by: { $0.key < $1.key }) where tones.contains(pc) { score += Double(w) }
                for (pc, w) in suspicious.sorted(by: { $0.key < $1.key }) where !tones.contains(pc) { score -= 1.6 * Double(w) + 0.25 }
                // Prefer the simplest name that covers what was heard.
                score -= 0.06 * Double(tones.count)
                score -= [0, 0.08, 0.18, 0.3][type.tier.rawValue - 1]
                if bass == root { score += 0.35 }
                var chord = Chord(root: root, type: type, style: style)
                if let bass, bass != root {
                    chord = chord.withBass(bass, style: style)
                    if !tones.contains(bass) { score -= 0.4 }
                }
                guesses.append(ChordGuess(chord: chord, score: score))
            }
        }
        // Ties keep the order built above (root, then type), so they rank the same every run.
        guesses = guesses.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }.map(\.element)
        return Array(guesses.prefix(limit))
    }
}

/// Decides over time whether the player is playing a target chord: the chord must check out
/// on several consecutive frames (≈21 ms apart), which rides out the smeared frames of the
/// strum itself and stray single-frame readings.
public struct ChordMatcher: Sendable {
    public var target: Chord
    public var lowestNote: Int
    public var requiredFrames: Int
    /// MIDI notes of the shape shown, when known; makes the check shape-aware.
    public var shape: [Int] = []
    public private(set) var streak = 0
    public private(set) var lastCheck: ChordCheck?
    private var previousLevel: Float = 0
    /// When above 0, also accept a chord whose tones are each heard often enough over this
    /// many recent frames, even if never all in the same frame. Quiet inner strings of a big
    /// chord (the 9th of a maj9, say) flicker in and out of detection; over a third of a
    /// second they still show up clearly, while a wrong chord's notes never do.
    public var windowFrames = 0
    private var recent: [ChordCheck] = []
    /// Share of the window each required tone must be heard in.
    public static let windowPresence = 0.3
    /// Most of the window a wrong note may show up in.
    public static let windowWrong = 0.2
    /// Most of the window a note outside the shape may show up on the low strings.
    public static let windowStray = 0.05
    /// Most of the window a faint note outside the chord may ring in.
    public static let windowFaint = 0.4
    /// Share of the window a string must be heard in before its overtones are excused.
    public static let windowSource = 0.1
    /// Frames needed before the window can decide.
    public static let windowMinimum = 12

    public init(target: Chord, lowestNote: Int = 40, requiredFrames: Int = 2) {
        self.target = target
        self.lowestNote = lowestNote
        self.requiredFrames = requiredFrames
    }

    /// Feeds one frame; returns true once the chord has been heard long enough.
    public mutating func process(_ frame: PolyphonicFrame) -> Bool {
        let check = shape.isEmpty
            ? ChordRecognizer.check(frame, against: target, lowestNote: lowestNote)
            : ChordRecognizer.check(frame, against: target, shape: shape, lowestNote: lowestNote)
        lastCheck = check
        // While the level is still climbing, strings are still being added (a slow strum or
        // an upstroke that hasn't reached the bass yet), so the chord isn't complete.
        let settled = frame.level <= previousLevel * 1.12
        previousLevel = frame.level
        streak = check.isMatch && settled ? streak + 1 : 0
        let pooled = windowMatch(check, sounding: !frame.notes.isEmpty)
        // With a known shape, the pooled string-by-string verdict has the final word: a
        // chord that shares most notes with the target (G for Gmaj9) can pass frame by frame.
        if !shape.isEmpty && windowFrames > 0 { return pooled }
        return streak >= requiredFrames || pooled
    }

    private mutating func windowMatch(_ check: ChordCheck, sounding: Bool) -> Bool {
        guard windowFrames > 0 else { return false }
        guard sounding else { recent.removeAll(); return false }
        recent.append(check)
        if recent.count > windowFrames { recent.removeFirst(recent.count - windowFrames) }
        guard recent.count >= min(windowFrames, Self.windowMinimum) else { return false }
        let n = Double(recent.count)
        for pc in target.requiredPitchClasses {
            let heard = recent.filter { !$0.missing.contains(pc) }.count
            if Double(heard) / n < Self.windowPresence { return false }
        }
        var wrong: [PitchClass: Int] = [:]
        for c in recent { for pc in c.extra { wrong[pc, default: 0] += 1 } }
        if wrong.values.contains(where: { Double($0) / n > Self.windowWrong }) { return false }
        let badBass = recent.filter { !$0.bassMatches }.count
        guard Double(badBass) / n <= 0.3 else { return false }
        guard !shape.isEmpty else { return true }
        // The low strings must not ring notes outside the shape: an A2 where the shape has a
        // B2 is what tells G from Gmaj9 when the upper strings agree.
        var faint: [PitchClass: Int] = [:]
        var stringShare: [Int: Int] = [:]
        for c in recent { for s in c.stringsHeard { stringShare[s, default: 0] += 1 } }
        let ringing = Set(stringShare.filter { Double($0.value) / n >= Self.windowSource }.keys)
        for c in recent {
            var wrong = c.faintExtra
            for (pc, sources) in c.overtoneOnly where sources.isDisjoint(with: ringing) { wrong.insert(pc) }
            for pc in wrong { faint[pc, default: 0] += 1 }
        }
        if faint.values.contains(where: { Double($0) / n > Self.windowFaint }) { return false }
        let stray = recent.filter(\.strayLowNote).count
        return Double(stray) / n <= Self.windowStray
    }

    public mutating func reset(target: Chord? = nil) {
        if let target { self.target = target }
        recent.removeAll()
        streak = 0
        lastCheck = nil
        previousLevel = 0
    }
}
