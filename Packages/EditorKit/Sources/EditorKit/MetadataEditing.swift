import Foundation
import ImageIOKit
import LibraryKit
import OSLog

/// What the user decides about a photo: whether it is a favorite, its rating, its pick / reject
/// flag, its keywords.
public nonisolated enum LibraryDecision: Hashable, Sendable {
    case favorite(Bool)
    case rating(Int)
    case flag(ItemFlag)
    case keywords([String])

    /// The name the Edit menu gives to undoing it.
    public var actionName: String {
        switch self {
        case .favorite: "Favorite"
        case .rating: "Rating"
        case .flag: "Flag"
        case .keywords: "Keywords"
        }
    }

    /// What the source writes for it.
    var change: AssetChange {
        switch self {
        case let .favorite(isFavorite): .favorite(isFavorite)
        case let .rating(rating): .rating(rating)
        case let .flag(flag): .flag(flag)
        case let .keywords(keywords): .keywords(keywords)
        }
    }
}

public extension LibrarySource {
    /// The decision of the same kind in place for a photo, read from the source's current state:
    /// what to write back to undo `decision`.
    func current(_ decision: LibraryDecision, of asset: LibraryAsset) async -> LibraryDecision {
        let now = self.asset(id: asset.id) ?? asset
        switch decision {
        case .favorite: return .favorite(now.isFavorite)
        case .rating: return .rating(now.rating)
        case .flag: return .flag(now.flag)
        case .keywords: return await .keywords(keywords(for: now))
        }
    }
}

/// Decisions about photos (rating, flag, keywords) and corrections to what they say about
/// themselves (their capture date, where they were taken), written through the library source for
/// one photo or many, as one undoable step.
public nonisolated enum MetadataEditing {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "MetadataEditing")
    static let captureDateActionName = "Adjust Date & Time"
    public static let locationActionName = "Assign Location"
    static let removeLocationActionName = "Remove Location"
    static let revertLocationActionName = "Revert to Original Location"
    static let pasteLocationActionName = "Paste Location"

    /// Writes a capture date per photo (nil removes a correction, see `LibrarySource.setCaptureDate`),
    /// as one undoable step. Returns the number of photos updated. Photos that fail are logged and
    /// skipped; when none could be written, the first error is thrown.
    @MainActor
    @discardableResult
    public static func setCaptureDates(_ dates: [(LibraryAsset, Date?)], in source: any LibrarySource, undoManager: UndoManager?) async throws -> Int {
        let count = try await write(dates, field: "Capture date", actionName: captureDateActionName, in: source, undoManager: undoManager,
                                    current: { source.captureDate(for: $0) }, change: { .captureDate($0) },
                                    again: { try await setCaptureDates($0, in: source, undoManager: nil) })
        logger.notice("Corrected the capture date of \(count) photos")
        return count
    }

    /// Writes a location per photo (nil removes a correction or the position, see
    /// `LibrarySource.setLocation`), as one undoable step. Returns the number of photos updated.
    /// Photos that fail are logged and skipped; when none could be written, the first error is thrown.
    @MainActor
    @discardableResult
    public static func setLocations(_ locations: [(LibraryAsset, GeoCoordinate?)], in source: any LibrarySource,
                                    undoManager: UndoManager?, actionName: String = locationActionName) async throws -> Int
    {
        let count = try await write(locations, field: "Location", actionName: actionName, in: source, undoManager: undoManager,
                                    current: { source.location(for: $0) }, change: { .location($0) },
                                    again: { try await setLocations($0, in: source, undoManager: nil) })
        logger.notice("Assigned a location to \(count) photos")
        return count
    }

    /// Gives these photos, and their JPEG twins, this location, as one undoable step. Photos already
    /// there are left alone; nothing is written, nor registered, when all are. Returns the number of
    /// photos updated.
    @MainActor
    @discardableResult
    public static func assignLocation(_ location: GeoCoordinate, to assets: [LibraryAsset], in source: any LibrarySource,
                                      undoManager: UndoManager?, actionName: String = locationActionName) async throws -> Int
    {
        let changes = source.withTwins(assets).compactMap { asset -> (LibraryAsset, GeoCoordinate?)? in
            if let current = source.location(for: asset), current.isAlmostEqual(to: location) {
                return nil
            }
            return (asset, location)
        }
        guard !changes.isEmpty else { return 0 }
        return try await setLocations(changes, in: source, undoManager: undoManager, actionName: actionName)
    }

    /// The place every one of these photos was taken, when they all say the same one (to about a
    /// meter); nil when they differ, or when none says one.
    @MainActor
    public static func sharedLocation(of assets: [LibraryAsset], in source: any LibrarySource) -> GeoCoordinate? {
        guard let first = assets.first.flatMap({ source.location(for: $0) }) else { return nil }
        return assets.dropFirst().allSatisfy { source.location(for: $0)?.isAlmostEqual(to: first) == true } ? first : nil
    }

    /// Copies the place these photos share. Returns false, leaving the clipboard as it was, when they
    /// share none.
    @MainActor
    @discardableResult
    public static func copyLocation(of assets: [LibraryAsset], in source: any LibrarySource, to clipboard: LocationClipboard = .shared) -> Bool {
        guard let location = sharedLocation(of: assets, in: source) else { return false }
        clipboard.copy(location)
        logger.notice("Copied the location of \(assets.count) photos")
        return true
    }

    /// Gives these photos, and their JPEG twins, the location on the pasteboard (copied here or in
    /// another app), as one undoable step. Returns the number of photos updated; throws
    /// `LocationPasteError` when the pasteboard holds no location. Reads the pasteboard: only for a
    /// paste the user asked for.
    @MainActor
    @discardableResult
    public static func pasteLocation(to assets: [LibraryAsset], in source: any LibrarySource, from clipboard: LocationClipboard = .shared,
                                     undoManager: UndoManager?) async throws -> Int
    {
        guard let location = clipboard.pastedLocation() else { throw LocationPasteError.noLocation }
        return try await assignLocation(location, to: assets, in: source, undoManager: undoManager, actionName: pasteLocationActionName)
    }

    /// Says these photos, and their JPEG twins, have no location, as one undoable step. Photos without
    /// one are left alone. Returns the number of photos updated.
    @MainActor
    @discardableResult
    public static func removeLocations(of assets: [LibraryAsset], in source: any LibrarySource, undoManager: UndoManager?) async throws -> Int {
        let changes = source.withTwins(assets).filter { source.location(for: $0) != nil }.map { ($0, GeoCoordinate?.none) }
        guard !changes.isEmpty else { return 0 }
        return try await setLocations(changes, in: source, undoManager: undoManager, actionName: removeLocationActionName)
    }

    /// Puts these photos, and their JPEG twins, back where their own files say they were taken, as one
    /// undoable step. Photos the source holds no other location for are left alone. Returns the
    /// number of photos updated.
    @MainActor
    @discardableResult
    public static func revertLocations(of assets: [LibraryAsset], in source: any LibrarySource, undoManager: UndoManager?) async throws -> Int {
        let changes = source.withTwins(assets).compactMap { asset in source.originalLocation(for: asset).map { (asset, $0.coordinate) } }
        guard !changes.isEmpty else { return 0 }
        return try await setLocations(changes, in: source, undoManager: undoManager, actionName: revertLocationActionName)
    }

    /// Writes a value per photo after recording the one in place, so the whole step can be undone;
    /// `again` is what the undo calls with the recorded values, and the redo with the new ones. All the
    /// photos go to the source in one `write`, which a large selection needs (see `LibrarySource.write`).
    @MainActor
    private static func write<Value: Sendable>(_ values: [(LibraryAsset, Value)], field: String, actionName: String, in source: any LibrarySource,
                                               undoManager: UndoManager?, current: @MainActor (LibraryAsset) -> Value,
                                               change: (Value) -> AssetChange,
                                               again: @escaping @MainActor ([(LibraryAsset, Value)]) async throws -> Int) async throws -> Int
    {
        let before = values.map { current($0.0) }
        let failures = await source.write(values.map { AssetChangeRequest(asset: $0.0, change: change($0.1)) })
        var previous: [(LibraryAsset, Value)] = []
        var written: [(LibraryAsset, Value)] = []
        var firstError: (any Error)?
        for (index, (asset, value)) in values.enumerated() {
            if let error = failures[index] {
                firstError = firstError ?? error
                logger.error("\(field, privacy: .public) of \(asset.id, privacy: .public) not written: \(error.localizedDescription, privacy: .public)")
            } else {
                previous.append((asset, before[index]))
                written.append((asset, value))
            }
        }
        if let undoManager, !written.isEmpty {
            register(with: undoManager, restore: previous, redo: written, in: source, actionName: actionName, again: again)
        }
        if written.isEmpty, let firstError {
            throw firstError
        }
        return written.count
    }

    /// Writes a decision per photo, after recording the ones in place so the whole step can be undone;
    /// the undo registers the redo the same way. All the photos go to the source in one `write`. Returns the number of photos updated. Photos that
    /// fail are logged and skipped; when none could be written, the first error is thrown.
    /// `applied` is told what an undo or a redo of the step wrote, for a view that keeps its own copy
    /// (the editor's keywords).
    @MainActor
    @discardableResult
    public static func apply(_ decisions: [(LibraryAsset, LibraryDecision)], in source: any LibrarySource, undoManager: UndoManager?,
                             applied: (@MainActor ([(LibraryAsset, LibraryDecision)]) -> Void)? = nil) async throws -> Int
    {
        var pending: [(asset: LibraryAsset, decision: LibraryDecision, before: LibraryDecision)] = []
        for (asset, decision) in decisions {
            let before = await source.current(decision, of: asset)
            // Already so: nothing to write, and nothing to undo.
            if before != decision {
                pending.append((asset, decision, before))
            }
        }
        let failures = await source.write(pending.map { AssetChangeRequest(asset: $0.asset, change: $0.decision.change) })
        var previous: [(LibraryAsset, LibraryDecision)] = []
        var written: [(LibraryAsset, LibraryDecision)] = []
        var firstError: (any Error)?
        for (index, item) in pending.enumerated() {
            if let error = failures[index] {
                firstError = firstError ?? error
                logger.error("\(item.decision.actionName, privacy: .public) of \(item.asset.id, privacy: .public) not written: \(error.localizedDescription, privacy: .public)")
            } else {
                previous.append((item.asset, item.before))
                written.append((item.asset, item.decision))
            }
        }
        if let undoManager, let actionName = written.first?.1.actionName {
            register(with: undoManager, restore: previous, redo: written, in: source, actionName: actionName, applied: applied)
        }
        if written.isEmpty, let firstError {
            throw firstError
        }
        return written.count
    }

    /// Same pattern as for the dates below: the undo registers its own inverse synchronously, then writes.
    @MainActor
    private static func register(with undoManager: UndoManager, restore: [(LibraryAsset, LibraryDecision)],
                                 redo: [(LibraryAsset, LibraryDecision)], in source: any LibrarySource, actionName: String,
                                 applied: (@MainActor ([(LibraryAsset, LibraryDecision)]) -> Void)?)
    {
        undoManager.registerUndo(withTarget: source as AnyObject) { _ in
            MainActor.assumeIsolated {
                register(with: undoManager, restore: redo, redo: restore, in: source, actionName: actionName, applied: applied)
            }
            Task { @MainActor in
                if await (try? apply(restore, in: source, undoManager: nil)) != nil {
                    applied?(restore)
                }
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Registers an undo that restores `restore`. Performed by the manager, it first registers its own
    /// inverse (the redo) synchronously, then writes; the source outlives the window's undo stack,
    /// which is what the target must do.
    @MainActor
    private static func register<Value: Sendable>(with undoManager: UndoManager, restore: [(LibraryAsset, Value)], redo: [(LibraryAsset, Value)],
                                                  in source: any LibrarySource, actionName: String,
                                                  again: @escaping @MainActor ([(LibraryAsset, Value)]) async throws -> Int)
    {
        undoManager.registerUndo(withTarget: source as AnyObject) { _ in
            MainActor.assumeIsolated {
                register(with: undoManager, restore: redo, redo: restore, in: source, actionName: actionName, again: again)
            }
            Task { @MainActor in
                _ = try? await again(restore)
            }
        }
        undoManager.setActionName(actionName)
    }
}
