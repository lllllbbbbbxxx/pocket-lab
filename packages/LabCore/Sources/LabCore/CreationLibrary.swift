import Foundation
import Observation

/// A saved work describes logic only. Selecting a target and starting a run are
/// deliberate, separate actions; no connection or runtime state is persisted.
public struct SavedCreation: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let when: CreationWhen
    public let shakeCooldown: TimeInterval? // Older works predate the cooldown setting.
    public let actions: [CreationAction]

    public init(_ definition: CreationDefinition) {
        id = definition.id; name = definition.name
        shakeCooldown = definition.shakeCooldown
        when = definition.when; actions = definition.actions
    }

    public func definition(targetID: UUID) -> CreationDefinition {
        CreationDefinition(id: id, name: name, targetID: targetID, when: when, actions: actions, shakeCooldown: shakeCooldown ?? CreationDefinition.defaultShakeCooldown)
    }
}

@Observable @MainActor public final class CreationLibrary {
    public private(set) var works: [SavedCreation]
    @ObservationIgnored private let fileURL: URL

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            works = try JSONDecoder().decode([SavedCreation].self, from: Data(contentsOf: fileURL))
        } else {
            works = []
        }
    }

    public func save(_ definition: CreationDefinition) throws {
        let saved = SavedCreation(definition)
        var next = works
        if let index = next.firstIndex(where: { $0.id == saved.id }) { next[index] = saved }
        else { next.append(saved) }
        try write(next)
        works = next
    }

    public func delete(id: String) throws {
        let next = works.filter { $0.id != id }
        try write(next)
        works = next
    }

    private func write(_ next: [SavedCreation]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(next)
        try data.write(to: fileURL, options: .atomic)
    }
}
