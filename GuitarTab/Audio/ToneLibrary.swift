import Foundation
import GuitarKit
import Observation

/// The listen-back presets: the three factory sounds and the player's own, the one being
/// edited, and saving. Every edit goes straight to the audio engine.
@MainActor
@Observable
final class ToneLibrary {
    private(set) var userPresets: [TonePreset]
    private(set) var selectedID: UUID
    /// The sound as edited now. It differs from the saved preset until saved or reverted.
    private(set) var current: TonePreset
    /// The block whose models and controls are shown.
    var selectedBlock: ToneBlockKind = .amp

    @ObservationIgnored private let audio: AudioMonitor
    @ObservationIgnored private let defaults: UserDefaults

    init(audio: AudioMonitor, defaults: UserDefaults = .standard) {
        self.audio = audio
        self.defaults = defaults
        let decoder = JSONDecoder()
        let user = (defaults.data(forKey: Keys.user)).flatMap { try? decoder.decode([TonePreset].self, from: $0) } ?? []
        let id = defaults.string(forKey: Keys.selected).flatMap(UUID.init(uuidString:)) ?? TonePreset.studioClean.id
        let saved = TonePreset.factory.first { $0.id == id } ?? user.first { $0.id == id } ?? .studioClean
        let edited = (defaults.data(forKey: Keys.current)).flatMap { try? decoder.decode(TonePreset.self, from: $0) }
        userPresets = user
        selectedID = saved.id
        current = (edited?.id == saved.id ? edited : nil) ?? saved
        audio.toneChanged(current)
    }

    var factory: [TonePreset] { TonePreset.factory }

    var saved: TonePreset? {
        TonePreset.factory.first { $0.id == selectedID } ?? userPresets.first { $0.id == selectedID }
    }

    var isModified: Bool { current != saved }

    // MARK: Choosing and saving

    func select(_ id: UUID) {
        guard let preset = TonePreset.factory.first(where: { $0.id == id }) ?? userPresets.first(where: { $0.id == id }) else { return }
        selectedID = id
        apply(preset)
    }

    func revert() {
        if let saved { apply(saved) }
    }

    /// Saves the current sound as a new preset of the player's own and selects it.
    func saveAsNew(name: String) {
        var p = current
        p.id = UUID()
        p.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? "My sound" : name
        p.isFactory = false
        p.summary = p.chainSummary
        p.detail = current.isFactory ? "From \(current.name)" : current.detail
        userPresets.append(p)
        selectedID = p.id
        persist()
        apply(p)
    }

    /// Overwrites the selected preset (only the player's own; factory sounds stay as shipped).
    func saveChanges() {
        guard let i = userPresets.firstIndex(where: { $0.id == selectedID }) else { return }
        var p = current
        p.summary = p.chainSummary
        userPresets[i] = p
        persist()
        apply(p)
    }

    func rename(_ id: UUID, to name: String) {
        guard let i = userPresets.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        userPresets[i].name = name
        if current.id == id { current.name = name }
        persist()
    }

    func delete(_ id: UUID) {
        userPresets.removeAll { $0.id == id }
        persist()
        if selectedID == id { select(TonePreset.studioClean.id) }
    }

    // MARK: Editing

    func setEnabled(_ kind: ToneBlockKind, _ on: Bool) {
        guard kind.canBypass else { return }
        current[kind].enabled = on
        changed()
    }

    func setModel(_ kind: ToneBlockKind, _ modelID: String) {
        current[kind].modelID = modelID
        if kind.canBypass { current[kind].enabled = true }
        followTempo()
        changed()
    }

    /// Puts an IR from the library in cab slot 0 or 1 (nil empties it).
    func setIR(_ slot: Int, _ id: UUID?) {
        current.setIR(slot, id)
        changed()
    }

    /// Rebuilds the sound, for example once the IR files have loaded.
    func refresh() { audio.toneChanged(current) }

    func value(_ kind: ToneBlockKind, _ parameter: String) -> Double { current[kind].value(kind, parameter) }

    func setValue(_ kind: ToneBlockKind, _ parameter: String, _ v: Double) {
        current[kind].setValue(kind, parameter, v)
        // Turning the Time knob takes the delay off tempo sync.
        if kind == .delay && parameter == "ms" { current[kind].setValue(kind, "sync", 0) }
        followTempo()
        changed()
    }

    func setTempo(_ bpm: Double) {
        current.tempo = min(max(bpm.rounded(), 40), 240)
        followTempo()
        changed()
    }

    /// While the delay is synced, the Time knob shows the synced time.
    private func followTempo() {
        let block = current[.delay]
        guard block.value(.delay, "sync") >= 0.5 else { return }
        let beats = [0.5, 0.75, 1, 1.5, 2]
        let i = min(max(Int(block.value(.delay, "division").rounded()), 0), beats.count - 1)
        current[.delay].setValue(.delay, "ms", (60 / current.tempo * beats[i] * 1000).rounded())
    }

    // MARK: Private

    private func apply(_ preset: TonePreset) {
        current = preset
        changed()
    }

    private func changed() {
        audio.toneChanged(current)
        defaults.set(selectedID.uuidString, forKey: Keys.selected)
        if let data = try? JSONEncoder().encode(current) { defaults.set(data, forKey: Keys.current) }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(userPresets) { defaults.set(data, forKey: Keys.user) }
    }

    private enum Keys {
        static let user = "userTonePresets"
        static let selected = "selectedTonePreset"
        static let current = "currentTone"
    }
}
