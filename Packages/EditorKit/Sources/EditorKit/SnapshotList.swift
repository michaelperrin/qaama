import Foundation
import LibraryKit
import Observation
import OSLog

/// The snapshots of one photo: what the History tab lists, kept by the library with the photo (its
/// sidecar in a folder, a file of the app for the Photos library) and written at each change.
///
/// Every change is an undoable step, registered on the source: it outlives the editor's model,
/// closed when the editor moves to another photo. There is one list per photo and source at a time
/// (`list(for:in:)`), which the undos hold: undone after the photo was opened again, a change shows.
@Observable
public final class SnapshotList {
    /// A change to the list, which knows how to be taken back.
    nonisolated enum Change: Equatable, Sendable {
        case add(EditSnapshot)
        case remove(EditSnapshot.ID)
        case rename(EditSnapshot.ID, String)

        /// Sorted by date: a snapshot whose deletion is undone goes back to its place.
        func applied(to snapshots: [EditSnapshot]) -> [EditSnapshot] {
            var changed = snapshots
            switch self {
            case let .add(snapshot):
                guard !snapshots.contains(where: { $0.id == snapshot.id }) else { return snapshots }
                changed.insert(snapshot, at: snapshots.firstIndex { $0.date > snapshot.date } ?? snapshots.endIndex)
            case let .remove(id):
                changed.removeAll { $0.id == id }
            case let .rename(id, name):
                guard let index = snapshots.firstIndex(where: { $0.id == id }) else { return snapshots }
                changed[index].name = name
            }
            return changed
        }

        /// What takes the change back once made to `snapshots`; nil when it changes nothing there.
        func inverse(in snapshots: [EditSnapshot]) -> Change? {
            switch self {
            case let .add(snapshot):
                return snapshots.contains { $0.id == snapshot.id } ? nil : .remove(snapshot.id)
            case let .remove(id):
                return snapshots.first { $0.id == id }.map(Change.add)
            case let .rename(id, name):
                guard let current = snapshots.first(where: { $0.id == id }), current.name != name else { return nil }
                return .rename(id, current.name)
            }
        }
    }

    /// Oldest first.
    public private(set) var snapshots: [EditSnapshot] = []
    /// False until the snapshots are read, and when they can't be: a change would write over them.
    public private(set) var isReady = false

    @ObservationIgnored private let assetID: LibraryAsset.ID
    @ObservationIgnored private let source: any LibrarySource
    /// The photo as last seen: an undo may come once the listing no longer holds it.
    @ObservationIgnored private var lastAsset: LibraryAsset?
    /// The last reading or write asked for; the next one waits for it.
    @ObservationIgnored private var tail: Task<Void, Never>?
    /// Tells a failure to who shows the list.
    @ObservationIgnored var onError: ((String) -> Void)?
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "SnapshotList")

    private struct Key: Hashable {
        var source: ObjectIdentifier
        var assetID: LibraryAsset.ID
    }

    private struct WeakList {
        weak var list: SnapshotList?
    }

    private static var lists: [Key: WeakList] = [:]

    /// The photo's list, the one an open editor or an undo already holds when there is one.
    static func list(for assetID: LibraryAsset.ID, in source: any LibrarySource) -> SnapshotList {
        let key = Key(source: ObjectIdentifier(source), assetID: assetID)
        if let list = lists[key]?.list {
            return list
        }
        lists = lists.filter { $0.value.list != nil }
        let list = SnapshotList(assetID: assetID, source: source)
        lists[key] = WeakList(list: list)
        return list
    }

    private init(assetID: LibraryAsset.ID, source: any LibrarySource) {
        self.assetID = assetID
        self.source = source
    }

    private var asset: LibraryAsset? {
        lastAsset = source.asset(id: assetID) ?? lastAsset
        return lastAsset
    }

    /// Reads what the library keeps, behind the writes in flight.
    func load() {
        enqueue { [self] in
            guard let asset else { return }
            let data = try await source.snapshotData(for: asset)
            snapshots = try await Task.detached { try EditSnapshot.snapshots(from: data) }.value
            isReady = true
        }
    }

    /// Makes a change, shown at once and then written, as one undoable step.
    func perform(_ change: Change, named actionName: String, undoManager: UndoManager?) {
        guard isReady, let inverse = change.inverse(in: snapshots) else { return }
        snapshots = change.applied(to: snapshots)
        if let undoManager {
            undoManager.registerUndo(withTarget: source as AnyObject) { [self] _ in
                MainActor.assumeIsolated {
                    perform(inverse, named: actionName, undoManager: undoManager)
                }
            }
            undoManager.setActionName(actionName)
        }
        enqueue { [self] in
            guard let asset else { throw LibrarySourceError.assetUnavailable }
            // On what is kept rather than on the list shown: another window may have changed it.
            let kept = try await source.snapshotData(for: asset)
            let data = try await Task.detached { try EditSnapshot.data(for: change.applied(to: EditSnapshot.snapshots(from: kept))) }.value
            try await source.saveSnapshotData(data, for: asset)
            logger.notice("\(actionName, privacy: .public): wrote \(data?.count ?? 0) bytes for \(asset.id, privacy: .public)")
        }
    }

    /// Waits for the readings and writes in flight.
    func waitUntilIdle() async {
        while let running = tail {
            await running.value
            if tail == running {
                tail = nil
            }
        }
    }

    /// Runs work behind the one in flight. A failure is told, and the list read again: what it
    /// shows must be what is kept.
    private func enqueue(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = tail
        tail = Task {
            await previous?.value
            do {
                try await work()
            } catch {
                logger.error("Snapshots of \(self.assetID, privacy: .public): \(error.localizedDescription, privacy: .public)")
                onError?(error.localizedDescription)
                await readAgain()
            }
        }
    }

    private func readAgain() async {
        do {
            guard let asset else { return }
            snapshots = try await EditSnapshot.snapshots(from: source.snapshotData(for: asset))
            isReady = true
        } catch {
            isReady = false
        }
    }
}
