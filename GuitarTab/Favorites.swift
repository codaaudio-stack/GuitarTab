import Foundation
import Observation
import GuitarKit

/// A chord the player hearted, with the shape they played it in.
struct FavoriteChord: Codable, Hashable, Identifiable {
    var root: Int
    var typeID: String
    var bass: Int?
    /// Frets per string, low to high (nil = muted). Nil when no particular shape was saved.
    var frets: [Int?]?
    var added = Date()

    var id: String { "\(root)|\(typeID)|\(bass.map(String.init) ?? "")|\(frets.map { $0.map { $0.map(String.init) ?? "x" }.joined(separator: "-") } ?? "")" }

    init(chord: Chord, voicing: Voicing?) {
        root = chord.root.pitchClass.value
        typeID = chord.type.id
        bass = chord.bass?.pitchClass.value
        frets = voicing?.frets
    }

    func chord(style: AccidentalStyle) -> Chord? {
        guard let type = ChordType.all.first(where: { $0.id == typeID }) else { return nil }
        return Chord(root: PitchClass(root), type: type, style: style).withBass(bass.map(PitchClass.init), style: style)
    }

    static func == (a: FavoriteChord, b: FavoriteChord) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// The player's hearted chords, saved between launches. Newest first.
@MainActor
@Observable
final class Favorites {
    private(set) var items: [FavoriteChord]
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "favoriteChords"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([FavoriteChord].self, from: $0) } ?? []
        // Testing aid: launch with `--demo-favorites N` to add N random chords and shapes.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--demo-favorites"), i + 1 < args.count, let n = Int(args[i + 1]) {
            addRandom(n)
        }
    }

    /// Adds random chords from every tier, each in one of its playable shapes.
    func addRandom(_ count: Int, tuning: Tuning = .standard) {
        var deck = LearnDeck(level: 0.5)
        var added = 0
        while added < count {
            deck.level = Double.random(in: 0...1)
            let chord = deck.next()
            let shapes = VoicingGenerator.voicings(for: chord, tuning: tuning)
            guard !shapes.isEmpty else { continue }
            let f = FavoriteChord(chord: chord, voicing: shapes[deck.voicingIndex(count: shapes.count)])
            guard !items.contains(f) else { continue }
            items.append(f)
            added += 1
        }
        save()
    }

    func removeAll() {
        items = []
        save()
    }

    func contains(_ chord: Chord, _ voicing: Voicing?) -> Bool {
        items.contains(FavoriteChord(chord: chord, voicing: voicing))
    }

    func toggle(_ chord: Chord, _ voicing: Voicing?) {
        let f = FavoriteChord(chord: chord, voicing: voicing)
        if let i = items.firstIndex(of: f) { items.remove(at: i) } else { items.insert(f, at: 0) }
        save()
    }

    /// A favorite the sidebar asked the Chords page to open; the page takes it when it shows.
    private(set) var pendingOpen: FavoriteChord?
    private(set) var openRequests = 0

    func requestOpen(_ f: FavoriteChord) {
        pendingOpen = f
        openRequests += 1
    }

    func takePendingOpen() -> FavoriteChord? {
        defer { pendingOpen = nil }
        return pendingOpen
    }

    func remove(_ f: FavoriteChord) {
        items.removeAll { $0 == f }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: Self.key) }
    }
}
