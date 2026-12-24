import Foundation

/// When each note last started. A note starts when it rings clearly louder than it did over
/// the quarter second before: a string picked now, not one left ringing from before (that
/// one only fades) or one that flickers in and out of the readings as it rings.
public struct NoteOnsets: Sendable {
    /// How much louder than before a note must be to count as started.
    public var rise: Float = 2
    /// How far back "before" looks.
    public var lookback = 0.25
    private var history: [(time: Double, energy: [Int: Float])] = []
    /// MIDI note → when it last started.
    public private(set) var started: [Int: Double] = [:]

    public init() {}

    public mutating func process(_ frame: PolyphonicFrame, time: Double) {
        var energy: [Int: Float] = [:]
        for n in frame.notes { energy[n.midi] = n.strength * frame.level }
        history.removeAll { $0.time < time - lookback }
        for n in frame.notes where n.strength >= 0.15 {
            let e = energy[n.midi] ?? 0
            let before = history.lazy.filter { $0.time <= time - 0.03 }.map { $0.energy[n.midi] ?? 0 }.max() ?? 0
            // The attack of one pick spans several readings: keep its first one.
            if e >= rise * before, (started[n.midi].map { time - $0 > 0.15 } ?? true) { started[n.midi] = time }
        }
        history.append((time, energy))
    }

    public mutating func reset() { history = []; started = [:] }
}

extension ChordRecognizer {
    /// Strings struck in this strum: of `strings` (notes that aren't another's harmonic or a
    /// faint echo, see `chordStrings`), those of `tones` whose note started since the strum
    /// began (`since`) and still rings. A note picked earlier and left ringing doesn't count.
    public static func struck(_ frames: [PolyphonicFrame], onsets: NoteOnsets, since: Double, tones: Set<PitchClass>) -> [Int] {
        // A pick's first readings are noisy (a burst of notes that are gone 50 ms later): a
        // string has to still be ringing in the latest readings.
        let latest = frames.suffix(3)
        func ringing(_ n: Int) -> Bool { latest.filter { f in f.notes.contains { $0.midi == n && $0.strength >= 0.1 } }.count >= min(2, latest.count) }
        func fresh(_ notes: [Int]) -> [(Int, Double)] {
            notes.filter(ringing).compactMap { n in onsets.started[n].map { (n, $0) } }.filter { $0.1 >= since }
        }
        var candidates = fresh(countedStrings(frames, tones: tones))
        // A loud octave or twelfth over a lower string counts only in a strum that already
        // struck two other tones of the chord: one note's harmonics never make a chord.
        let others = Set(candidates.map { PitchClass($0.0) })
        candidates += fresh(loudOvertoneStrings(frames, tones: tones)).filter { c in others.subtracting([PitchClass(c.0)]).count >= 2 }
        return candidates.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// Chord tones an octave or a twelfth above a lower note that `strings` drops as its
    /// harmonic, but that ring too loud for one: at least `loudOvertone` of that note's
    /// strength, nearly as loud (D♭ x-4-6-6-6-4's G♯4 over the C♯3). `struck` still needs them to start in
    /// this strum, so a note left ringing from before on the new bass's harmonic never counts.
    static func loudOvertoneStrings(_ frames: [PolyphonicFrame], tones: Set<PitchClass>, highest: Int = 76) -> [Int] {
        guard !frames.isEmpty else { return [] }
        let pooled = ChordFollower.pooled(frames)
        let strength = Dictionary(pooled.notes.map { ($0.midi, $0.strength) }, uniquingKeysWith: max)
        let clear = pooled.notes.filter { $0.strength >= 0.15 }.map(\.midi)
        let kept = Set(strings(pooled))
        return clear.filter { n in
            n <= highest && !kept.contains(n) && tones.contains(PitchClass(n))
                && clear.contains { m in m < n && [12, 19].contains(n - m) }
                && clear.filter { m in m < n && [12, 19].contains(n - m) }.allSatisfy { m in (strength[n] ?? 0) >= loudOvertone * (strength[m] ?? 1) }
                // Not also a higher harmonic of something lower still: that one is an overtone.
                && !clear.contains { m in m < n && ![12, 19].contains(n - m) && [24, 28, 31, 34, 36].contains(n - m) }
        }
    }
    /// How loud, against its lower note, an octave or twelfth must ring to be a string.
    public static let loudOvertone: Float = 0.9

    /// How long before the level jump a strum's first string may have started (the low strings
    /// of a gentle strum ring before the level has doubled).
    public static let strumLead = 0.3

    /// The chord as heard, or nil when it wasn't one: three of its tones or more struck together
    /// on separate strings. A power chord needs its root and 5th and no 3rd; any other chord
    /// struck with just its root and 5th is heard as that power chord. `otherTonesHeard` is no
    /// longer used: kept so callers don't change.
    public static func confirmed(_ chord: Chord, frames: [PolyphonicFrame], onsets: NoteOnsets, since: Double,
                                 style: AccidentalStyle = .sharps, otherTonesHeard: Bool = false) -> Chord? {
        confirmed(chord, struck: struck(frames, onsets: onsets, since: since, tones: chord.pitchClasses), style: style, otherTonesHeard: otherTonesHeard)
    }

    /// The same, from the strings struck (MIDI notes).
    public static func confirmed<S: Collection>(_ chord: Chord, struck notes: S, style: AccidentalStyle = .sharps,
                                                otherTonesHeard: Bool = false) -> Chord? where S.Element == Int {
        let pcs = Set(notes.map { PitchClass($0) })
        let root = chord.root.pitchClass, fifth = root + 7
        // A power chord's root and 5th sit on neighbouring strings: a 4th or 5th apart, or an
        // octave more. Not a high note over an open low string humming along.
        let powerChord = notes.contains { r in PitchClass(r) == root && notes.contains { f in PitchClass(f) == fifth && abs(f - r) <= 19 } }
        // A power chord is its root and 5th alone: a 3rd struck with them makes it a full chord.
        if chord.type.id == "5" {
            let third = pcs.contains(root + 3) || pcs.contains(root + 4)
            return powerChord && !third ? chord : nil
        }
        if pcs.count >= 3 { return chord }
        // Only a root and 5th struck: a power chord, even when the chord's 3rd was heard too.
        // That "3rd" is mostly the root's 5th harmonic or a string left ringing, and a soft
        // high 3rd that rang alone is heard as it rings in (the follower's refine).
        guard powerChord, pcs.count == 2, let five = ChordType.all.first(where: { $0.id == "5" }) else { return nil }
        let bass = chord.bassPitch
        return Chord(root: root, type: five, style: style).withBass(bass == root || bass != fifth ? nil : bass, style: style)
    }
}
