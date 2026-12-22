import EditModel
import Foundation

/// A version of a photo's edit the user named, to come back to it later. Unlike the steps of the
/// history, which record themselves and are trimmed, a snapshot is there until it is deleted.
public nonisolated struct EditSnapshot: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var name: String
    /// When it was made, to the second: the sidecar holds it readable.
    public let date: Date
    /// The whole edit, as for a step of the history.
    public let recipe: EditRecipe

    public init(id: UUID = UUID(), name: String, date: Date = Date(), recipe: EditRecipe) {
        self.id = id
        self.name = name
        self.date = Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down))
        self.recipe = recipe
    }

    /// The name a new snapshot gets until the user gives it one: "Snapshot 3" after "Snapshot 2",
    /// whatever was deleted or renamed in between.
    static func nextName(after snapshots: [EditSnapshot]) -> String {
        let prefix = "Snapshot "
        let numbers = snapshots.compactMap { $0.name.hasPrefix(prefix) ? Int($0.name.dropFirst(prefix.count)) : nil }
        return prefix + String((numbers.max() ?? 0) + 1)
    }

    /// What the library keeps of a photo's snapshots (`LibrarySource.saveSnapshotData`); nil for none.
    static func data(for snapshots: [EditSnapshot]) throws -> Data? {
        snapshots.isEmpty ? nil : try PathPooledDocument.data(for: snapshots, dates: .iso8601)
    }

    static func snapshots(from data: Data?) throws -> [EditSnapshot] {
        try data.map { try PathPooledDocument.entries(from: $0, dates: .iso8601) } ?? []
    }
}

/// A state of a photo's edit the History tab lists: a step of its history, or a snapshot.
public nonisolated enum EditVersion: Hashable, Sendable {
    case step(EditHistoryEntry.ID)
    case snapshot(EditSnapshot.ID)
}
