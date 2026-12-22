import EditModel
import Foundation
import LibraryKit
import OSLog
import RenderEngine

/// Copy and paste adjustments from the grid, without opening the editor: reads or writes the saved
/// recipe of a photo, rendering the full-size result the source needs.
public nonisolated enum BatchEditing {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "BatchEditing")

    /// Copies the saved adjustments of a photo (nothing happens if it has none).
    @MainActor
    public static func copyAdjustments(of asset: LibraryAsset, from source: any LibrarySource, to clipboard: AdjustmentsClipboard = .shared) async throws {
        guard !asset.isVideo else { throw BatchError.nothingToCopy }
        let input = try await source.editingInput(for: asset)
        defer { source.endEditing(asset) }
        guard let data = input.recipeData, let recipe = try? EditRecipe(jsonData: data) else {
            throw BatchError.nothingToCopy
        }
        clipboard.copy(recipe.global)
    }

    /// Pastes the copied adjustments onto each photo, keeping each photo's crop, and saves. The change
    /// is registered with `undoManager` as one undoable step. Returns the number of photos updated;
    /// errors on individual photos are logged and skipped.
    @MainActor
    @discardableResult
    public static func pasteAdjustments(to assets: [LibraryAsset], in source: any LibrarySource, from clipboard: AdjustmentsClipboard = .shared,
                                        undoManager: UndoManager? = nil, history: EditHistoryStore? = nil) async throws -> Int
    {
        guard let adjustments = clipboard.adjustments else { throw BatchError.clipboardEmpty }
        let changes = assets.map { asset -> (LibraryAsset, RecipeChange) in
            (asset, { saved in
                var recipe = recipe(from: saved)
                recipe.global = adjustments
                return try recipe.jsonData()
            })
        }
        return await write(changes, in: source, undoManager: undoManager, actionName: "Paste Adjustments", history: history)
    }

    /// Turns or mirrors each photo as it is seen, keeping its adjustments and its crop, and saves, as
    /// one undoable step. Returns the number of photos updated; a photo that fails is logged and skipped.
    @MainActor
    @discardableResult
    public static func apply(_ change: GeometryChange, to assets: [LibraryAsset], in source: any LibrarySource,
                             undoManager: UndoManager? = nil, history: EditHistoryStore? = nil) async throws -> Int
    {
        let changes = assets.map { asset -> (LibraryAsset, RecipeChange) in
            (asset, { saved in
                var recipe = recipe(from: saved)
                let geometry = (recipe.geometry ?? Geometry()).applying(change)
                // Back to untouched (four turns, two flips): no geometry, so the photo reverts if nothing else is edited.
                recipe.geometry = geometry.isIdentity ? nil : geometry
                return try recipe.jsonData()
            })
        }
        return await write(changes, in: source, undoManager: undoManager, actionName: change.actionName, history: history)
    }

    /// What a photo's recipe becomes, given the one it has (nil: none, and nil back reverts it).
    typealias RecipeChange = @MainActor (Data?) throws -> Data?

    /// The saved recipe, or a neutral one when there is none (or one in a format no longer read).
    private static func recipe(from data: Data?) -> EditRecipe {
        data.flatMap { try? EditRecipe(jsonData: $0) } ?? EditRecipe()
    }

    /// The steps a batch edit added to the histories of its photos, by photo: what its undo takes
    /// back out. A reference, because an undo is registered before the redo it holds has written.
    @MainActor
    final class RecordedSteps {
        var entryIDs: [LibraryAsset.ID: EditHistoryEntry.ID] = [:]
    }

    /// Changes and saves the recipe of each photo, reading each photo once, and records the recipes
    /// they had so the whole step can be undone; the undo registers the redo the same way. Returns
    /// the number of photos updated; a photo that fails is logged and skipped, and left out of the
    /// undo. The videos of a selection are left as they are: there is no recipe for a video.
    ///
    /// Each photo's history gets the change as a step, noted in `recorded`; when `undoing` is
    /// given the write is an undo, and takes those steps back out instead.
    @MainActor
    @discardableResult
    static func write(_ changes: [(LibraryAsset, RecipeChange)], in source: any LibrarySource, undoManager: UndoManager?, actionName: String,
                      history: EditHistoryStore? = nil, recorded: RecordedSteps = RecordedSteps(), undoing: RecordedSteps? = nil) async -> Int
    {
        var previous: [(LibraryAsset, Data?)] = []
        var written: [(LibraryAsset, Data?)] = []
        for (asset, change) in changes where !asset.isVideo {
            do {
                let input = try await source.editingInput(for: asset)
                defer { source.endEditing(asset) }
                let recipeData = try change(input.recipeData)
                let recipe = try recipeData.map { try EditRecipe(jsonData: $0) } ?? EditRecipe()
                let rendered = recipe.isIdentity ? Data() : try await Task.detached(priority: .userInitiated) {
                    try await EditRenderer.jpeg(imageURL: input.imageURL, image: input.image, recipe: recipe)
                }.value
                try await source.saveEdit(EditingOutput(recipeData: recipe.jsonData(), renderedJPEG: rendered, isReset: recipe.isIdentity), for: asset)
                previous.append((asset, input.recipeData))
                written.append((asset, recipeData))
                if let undoing {
                    if let entryID = undoing.entryIDs[asset.id] {
                        await history?.remove(entryID, for: asset.id)
                    }
                } else if let history {
                    let entry = EditHistoryEntry(name: actionName, recipe: recipe)
                    await history.record(entry, after: Self.recipe(from: input.recipeData), for: asset.id)
                    recorded.entryIDs[asset.id] = entry.id
                }
            } catch {
                logger.error("Writing adjustments failed for \(asset.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        if let undoManager, !written.isEmpty {
            register(with: undoManager, restore: previous, redo: written, in: source, actionName: actionName, history: history, recorded: recorded,
                     isUndo: true)
        }
        return written.count
    }

    /// Registers an undo that restores `restore`. Performed by the manager, it first registers its own
    /// inverse (the redo) synchronously, then writes; the source outlives the window's undo stack,
    /// which is what the target must do.
    ///
    /// `recorded` holds the history steps of the change being inverted when `isUndo`, and is where
    /// the redo notes its own otherwise, for the undo registered with it.
    @MainActor
    private static func register(with undoManager: UndoManager, restore: [(LibraryAsset, Data?)], redo: [(LibraryAsset, Data?)],
                                 in source: any LibrarySource, actionName: String, history: EditHistoryStore?, recorded: RecordedSteps, isUndo: Bool)
    {
        undoManager.registerUndo(withTarget: source as AnyObject) { _ in
            MainActor.assumeIsolated {
                // The redo of an undo records new steps; the undo of that redo takes those back out.
                let next = isUndo ? RecordedSteps() : recorded
                register(with: undoManager, restore: redo, redo: restore, in: source, actionName: actionName, history: history, recorded: next,
                         isUndo: !isUndo)
                Task { @MainActor in
                    await write(restore.map { asset, data in (asset, { _ in data }) }, in: source, undoManager: nil, actionName: actionName,
                                history: history, recorded: next, undoing: isUndo ? recorded : nil)
                }
            }
        }
        undoManager.setActionName(actionName)
    }

    public enum BatchError: Error, LocalizedError {
        case nothingToCopy
        case clipboardEmpty

        public var errorDescription: String? {
            switch self {
            case .nothingToCopy: "This photo has no adjustments to copy."
            case .clipboardEmpty: "Copy adjustments from a photo first."
            }
        }
    }
}
