import Foundation

public extension Scale {
    /// The preferred spelling of a root for this scale type, unless the other spelling needs
    /// fewer double sharps or flats (G♯ major has an F𝄪; A♭ major is the same scale without it).
    static func readable(root: PitchClass, type: ScaleType, style: AccidentalStyle) -> Scale {
        func doubles(_ s: Scale) -> Int { s.notes.filter { abs($0.accidental) > 1 }.count }
        let preferred = Scale(root: root, type: type, style: style)
        let other = Scale(root: root, type: type, style: style == .sharps ? .flats : .sharps)
        return doubles(other) < doubles(preferred) ? other : preferred
    }

    /// One comfortable way through the range: every pitch once, lowest to highest, staying
    /// near the hand instead of listing the same pitch on several strings.
    func path(in frets: ClosedRange<Int>, tuning: Tuning) -> [FretPosition] {
        /// The best way to arrive at one position, knowing where the hand settled on its string.
        struct Step {
            let position: FretPosition
            let firstFret: Int
            let count: Int
            let cost: Double
            let previous: Int?
        }
        let byPitch = Dictionary(grouping: positions(in: frets, tuning: tuning)) {
            tuning.midiNote(string: $0.string, fret: $0.fret)
        }
        var layers: [[Step]] = []
        for pitch in byPitch.keys.sorted() {
            var layer: [Step] = []
            for p in byPitch[pitch]!.sorted(by: { $0.string < $1.string }) {
                guard let last = layers.last else {
                    layer.append(Step(position: p, firstFret: p.fret, count: 1, cost: 0, previous: nil))
                    continue
                }
                // Keep the best arrival for each place the hand could have settled.
                var best: [Int: Step] = [:]
                for (i, from) in last.enumerated() {
                    let sameString = from.position.string == p.string
                    let first = sameString ? from.firstFret : p.fret
                    let count = sameString ? from.count + 1 : 1
                    var cost = from.cost
                    if sameString {
                        cost += Double(max(0, p.fret - first - 4)) * 2 + Double(max(0, count - 3)) * 3
                    } else {
                        cost += Double(abs(p.fret - from.firstFret))
                        // Skipping a string, or going back to a lower one, only when there's no other way.
                        let jump = p.string - from.position.string
                        cost += jump < 0 ? 1000 : Double(jump - 1) * 10
                    }
                    let key = first * 100 + count
                    if cost < best[key]?.cost ?? .infinity {
                        best[key] = Step(position: p, firstFret: first, count: count, cost: cost, previous: i)
                    }
                }
                layer += best.keys.sorted().map { best[$0]! }
            }
            layers.append(layer)
        }
        guard let end = layers.last else { return [] }
        var index = end.indices.min { end[$0].cost < end[$1].cost }
        var result: [FretPosition] = []
        for layer in layers.reversed() {
            guard let i = index else { break }
            result.append(layer[i].position)
            index = layer[i].previous
        }
        return result.reversed()
    }

    /// The path played there and back: low to high, high to low, and so on. The note where it
    /// turns is played once, at the end of the run that reaches it.
    static func runs(of path: [FretPosition], count: Int) -> [[FretPosition]] {
        (0..<max(count, 1)).map { i in
            i == 0 ? path : (i % 2 == 1 ? Array(path.dropLast().reversed()) : Array(path.dropFirst()))
        }
    }
}

/// Where Scale mode goes after a range is played through.
public enum RangeOrder: String, Codable, CaseIterable, Sendable {
    case downThenUp, upThenDown, random
}

/// Moves a fret range along the neck. The neck is covered by windows as wide as the range,
/// laid out from where the player put it, each sharing one fret with the next.
public struct RangeWalker: Sendable {
    /// Fewest frets between the low and high end of a range: a hand's width.
    public static let minimumSpan = 3

    public private(set) var range: ClosedRange<Int>
    public private(set) var lastFret: Int
    public var order: RangeOrder { didSet { if order != oldValue { goingUp = order == .upThenDown } } }
    /// Which way the next move goes (not used by `random`).
    public private(set) var goingUp: Bool
    private var anchor: Int
    private var rng: SplitMix

    public init(range: ClosedRange<Int>, order: RangeOrder, lastFret: Int, seed: UInt64 = .random(in: 0 ... .max)) {
        self.lastFret = lastFret
        self.range = Self.fitted(range, lastFret: lastFret)
        self.order = order
        goingUp = order == .upThenDown
        anchor = self.range.lowerBound
        rng = SplitMix(seed: seed)
    }

    private var span: Int { range.upperBound - range.lowerBound }

    /// The low fret of every window, from the nut up.
    var windows: [Int] {
        let top = lastFret - span
        var lows = Set([0, top])
        var low = anchor
        while low > 0 { lows.insert(low); low -= span }
        low = anchor
        while low < top { lows.insert(low); low += span }
        return lows.sorted()
    }

    public var canMoveDown: Bool { range.lowerBound > 0 }
    public var canMoveUp: Bool { range.upperBound < lastFret }

    /// Puts the range where the player chose; the walk starts over from there.
    public mutating func place(_ new: ClosedRange<Int>) {
        range = Self.fitted(new, lastFret: lastFret)
        anchor = range.lowerBound
        goingUp = order == .upThenDown
    }

    /// Changes the length of the neck, keeping the range on it.
    public mutating func setLastFret(_ fret: Int) {
        guard fret != lastFret else { return }
        lastFret = fret
        place(range)
    }

    /// One window toward the nut or toward the body, on request.
    public mutating func move(up: Bool) {
        let lows = windows
        guard let i = lows.firstIndex(of: range.lowerBound) else { return }
        let next = i + (up ? 1 : -1)
        if lows.indices.contains(next) { go(to: lows[next]) }
    }

    /// The range to play after this one, in the chosen order, turning around at each end.
    public mutating func advance() {
        let lows = windows
        guard lows.count > 1, let i = lows.firstIndex(of: range.lowerBound) else { return }
        if order == .random {
            let others = lows.filter { $0 != range.lowerBound }
            go(to: others[Int(rng.unit() * Double(others.count))])
            return
        }
        if i == 0 { goingUp = true } else if i == lows.count - 1 { goingUp = false }
        go(to: lows[i + (goingUp ? 1 : -1)])
    }

    private mutating func go(to low: Int) { range = low...(low + span) }

    /// The nearest range that is on the neck and at least a hand wide.
    static func fitted(_ range: ClosedRange<Int>, lastFret: Int) -> ClosedRange<Int> {
        let span = min(max(range.upperBound - range.lowerBound, minimumSpan), lastFret)
        let low = min(max(range.lowerBound, 0), lastFret - span)
        return low...(low + span)
    }
}

/// Dragging on the fret numbers: an end of the range stretches it, the middle slides it.
public struct RangeDrag: Sendable {
    private enum Grab { case low, high, middle }
    private let grab: Grab
    private let start: ClosedRange<Int>
    private let startFret: Int
    private let lastFret: Int

    /// `fret` is where the drag began. Outside the range it takes hold of the nearer end.
    public init(range: ClosedRange<Int>, at fret: Int, lastFret: Int) {
        start = range
        startFret = fret
        self.lastFret = lastFret
        grab = fret <= range.lowerBound ? .low : (fret >= range.upperBound ? .high : .middle)
    }

    /// The range once the pointer is at `fret`.
    public func range(at fret: Int) -> ClosedRange<Int> {
        let least = RangeWalker.minimumSpan
        switch grab {
        case .low: return max(0, min(fret, start.upperBound - least))...start.upperBound
        case .high: return start.lowerBound...min(lastFret, max(fret, start.lowerBound + least))
        case .middle:
            let shift = min(max(fret - startFret, -start.lowerBound), lastFret - start.upperBound)
            return (start.lowerBound + shift)...(start.upperBound + shift)
        }
    }
}

/// Follows single notes against the scale notes in a fret range. Notes count in any order.
/// The analysis thread feeds steady notes; the screen reads the latest state. Thread-safe.
///
/// A pitch sounds the same on every string, so notes are tracked by pitch, not by position.
///
/// The range can be asked for several times over, as runs that turn around at each end. A run
/// is done when all its notes have been played. A note missed on the way still has to be
/// played, but the player needn't stop for it: once the turn is reached, notes played again
/// count for the run after.
public final class ScaleTracker: @unchecked Sendable {
    public struct State: Equatable, Sendable {
        /// Changes with every new target, so the screen can tell states apart.
        public var generation = 0
        /// Pitches (MIDI) played so far in each run. A run after the first starts with the note
        /// it turns on, already played.
        public var runs: [Set<Int>] = [[]]
        /// The run being played, from 0.
        public var run = 0
        /// Pitches played so far in this run.
        public var played: Set<Int> { runs[run] }
        /// The right note sounding now.
        public var current: Int?
        /// The run that note counted for.
        public var currentRun = 0
        /// A note sounding now that isn't in the scale.
        public var wrong: Int?
        /// A scale note sounding now that is outside the range.
        public var outside: Int?
        /// Wrong notes since the target was set.
        public var mistakes = 0
        /// True once every pitch has been played in every run; stays true until the next target.
        public var complete = false
        /// Seconds from the first right note to the last.
        public var seconds: Double?

        public init() {}
    }

    /// How long a right note must hold (seconds). Just after a pick the reading can sit an
    /// octave or more too high for two chord frames (≈ 43 ms); this outlasts them, and is
    /// still short enough for a steady run.
    public var holdTime = 0.055
    /// A note cut off sooner by the next one still counts from here, if it wasn't a misread.
    public var briefHoldTime = 0.02
    /// How long a note must hold before it is called wrong, so slides and misreads aren't.
    public var wrongHoldTime = 0.12

    private let lock = NSLock()
    private var state = State()
    private var pitches: Set<Int> = []
    private var pitchClasses: Set<PitchClass> = []
    private var candidate: Int?
    private var since = 0.0
    private var firstTime: Double?
    private var lastCredited: Int?
    private var judged = false
    /// The note sounding now has been counted.
    private var counted = false
    /// The note still ringing when the target was set. It counts only once picked again.
    private var ringing: Int?
    private var quietest: Float = .infinity
    private var silentSince: Double?

    public init() {}

    /// Starts listening for these pitches (empty stops). Returns the new generation.
    @discardableResult
    public func setTarget(pitches: Set<Int>, scale: Set<PitchClass>, runs: Int = 1) -> Int {
        lock.lock(); defer { lock.unlock() }
        self.pitches = pitches
        pitchClasses = scale
        ringing = candidate
        quietest = .infinity
        firstTime = nil
        lastCredited = nil
        judged = false
        counted = false
        var fresh = State()
        fresh.runs = (0..<max(runs, 1)).map { i in
            i == 0 ? [] : Set([Self.turn(after: i - 1, pitches)].compactMap { $0 })
        }
        fresh.generation = state.generation + 1
        state = fresh
        return state.generation
    }

    public func read() -> State {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    /// Feeds the steady note heard now (nil for none), its level and the stream time in seconds.
    public func process(note: Int?, level: Float, time: Double) {
        lock.lock(); defer { lock.unlock() }
        if note != candidate {
            if let old = candidate, let note { creditBrief(old, followedBy: note, at: time) }
            candidate = note
            since = time
            judged = false
            counted = false
        }
        guard let note else {
            state.current = nil
            state.wrong = nil
            state.outside = nil
            if silentSince == nil { silentSince = time }
            if time - (silentSince ?? time) > 0.15 { ringing = nil }
            return
        }
        silentSince = nil
        guard !pitches.isEmpty, !state.complete else { return }

        if let old = ringing {
            if note != old {
                // A brief misread of the ringing note mustn't free it.
                guard time - since >= holdTime else { return }
                ringing = nil
            } else if level > quietest * 1.6 {
                ringing = nil
                since = time
            } else {
                if level > 0 { quietest = min(quietest, level) }
                return
            }
        }

        let held = time - since
        if pitches.contains(note) {
            guard held >= holdTime else { return }
            state.current = note
            state.wrong = nil
            state.outside = nil
            if !counted {
                counted = true
                credit(note, at: time)
            }
        } else {
            state.current = nil
            guard held >= wrongHoldTime, !judged else { return }
            judged = true
            if pitchClasses.contains(PitchClass(note)) {
                state.outside = note
                state.wrong = nil
            } else {
                state.wrong = note
                state.outside = nil
                state.mistakes += 1
            }
        }
    }
    private func credit(_ note: Int, at time: Double) {
        if firstTime == nil { firstTime = since }
        lastCredited = note
        let run = state.run, next = run + 1
        state.currentRun = run
        if !state.runs[run].contains(note) {
            state.runs[run].insert(note)
        } else if next < state.runs.count, let turn = Self.turn(after: run, pitches), state.runs[run].contains(turn),
                  !state.runs[next].contains(note) {
            state.runs[next].insert(note)
            state.currentRun = next
        } else if run > 0, note == Self.turn(after: run - 1, pitches) {
            state.currentRun = run - 1
        }
        while state.runs[state.run] == pitches {
            guard state.run + 1 < state.runs.count else {
                state.complete = true
                state.seconds = time - (firstTime ?? time)
                return
            }
            state.run += 1
        }
    }

    /// The note where a run turns around: the top of the first, the bottom of the second.
    private static func turn(after run: Int, _ pitches: Set<Int>) -> Int? {
        run % 2 == 0 ? pitches.max() : pitches.min()
    }

    /// In a fast run a note can end before `holdTime`. It counts if it is near the last note, as
    /// in a run, and the reading didn't then fall the way a misread overtone does: by an octave
    /// or more, or from one overtone to the next (a fifth or a fourth).
    private func creditBrief(_ note: Int, followedBy next: Int, at time: Double) {
        let drop = note - next
        guard !counted, pitches.contains(note), !state.complete, ringing == nil, time - since >= briefHoldTime,
              let last = lastCredited, abs(note - last) <= 7,
              drop < 11, drop != 5, drop != 7 else { return }
        credit(note, at: time)
    }
}
