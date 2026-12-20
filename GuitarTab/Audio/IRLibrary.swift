import AVFoundation
import Foundation
import GuitarKit
import Observation

/// Cab impulse responses the player loaded. Each file is copied into the app's own storage, so
/// it keeps working if the original moves; presets refer to it by id.
@MainActor
@Observable
final class IRLibrary {
    struct Item: Codable, Identifiable, Equatable {
        let id: UUID
        var name: String
        let file: String
        var seconds: Double
        var sampleRate: Double
    }

    private(set) var items: [Item] = []
    /// Called after IRs finish loading, so the sound can be rebuilt with them.
    @ObservationIgnored var onLoaded: () -> Void = {}

    @ObservationIgnored private let folder: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("GuitarTab/Impulses", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")),
           let saved = try? JSONDecoder().decode([Item].self, from: data) {
            items = saved
        }
        let folder = self.folder, items = self.items
        Task.detached(priority: .userInitiated) {
            for item in items {
                if let ir = try? Self.decode(folder.appendingPathComponent(item.file)) {
                    ImpulseStore.shared.set(item.id, ir)
                }
            }
            await MainActor.run { self.onLoaded() }
        }
    }

    func item(_ id: UUID?) -> Item? { id.flatMap { id in items.first { $0.id == id } } }

    /// Copies an IR file in and returns its id.
    func importFile(_ url: URL) async throws -> UUID {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let ext = url.pathExtension.isEmpty ? "wav" : url.pathExtension.lowercased()
        let dest = folder.appendingPathComponent("\(id.uuidString).\(ext)")
        try FileManager.default.copyItem(at: url, to: dest)
        do {
            let ir = try await Task.detached { try Self.decode(dest) }.value
            ImpulseStore.shared.set(id, ir)
            items.append(Item(id: id, name: url.deletingPathExtension().lastPathComponent, file: dest.lastPathComponent,
                              seconds: Double(ir.samples.count) / ir.sampleRate, sampleRate: ir.sampleRate))
            items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            persist()
            return id
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
    }

    func remove(_ id: UUID) {
        guard let item = item(id) else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(item.file))
        items.removeAll { $0.id == id }
        ImpulseStore.shared.set(id, nil)
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        }
    }

    enum IRError: LocalizedError {
        case empty
        var errorDescription: String? { "That file has no audio in it." }
    }

    /// Reads up to 1 s of the file, mixed to mono.
    nonisolated static func decode(_ url: URL) throws -> ImpulseStore.Impulse {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(min(file.length, AVAudioFramePosition(format.sampleRate)))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw IRError.empty }
        try file.read(into: buffer, frameCount: frames)
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { throw IRError.empty }
        let n = Int(buffer.frameLength), channels = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: n)
        for c in 0..<channels {
            for i in 0..<n { mono[i] += data[c][i] / Float(channels) }
        }
        return .init(samples: mono, sampleRate: format.sampleRate)
    }
}
