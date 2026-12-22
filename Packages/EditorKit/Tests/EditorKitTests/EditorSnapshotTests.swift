import CoreGraphics
import CoreImage
import EditModel
@testable import EditorKit
import Foundation
import LibraryKit
import RenderEngine
import Testing

/// Snapshots: named versions of a photo's edit, kept by the library with the photo.
@MainActor
struct EditorSnapshotTests {
    private func openedModel(in source: SampleLibrarySource, index: Int = 0, undoManager: UndoManager? = nil) async -> EditorModel {
        let model = EditorModel(assetID: source.assets[index].id, source: source, renderer: nil)
        model.undoManager = undoManager
        await model.open()
        await model.snapshots.waitUntilIdle()
        return model
    }

    /// What the library keeps for the photo.
    private func kept(_ source: SampleLibrarySource, _ id: LibraryAsset.ID) async throws -> [EditSnapshot] {
        let asset = try #require(source.asset(id: id))
        return try await EditSnapshot.snapshots(from: source.snapshotData(for: asset))
    }

    private func names(_ model: EditorModel) -> [String] {
        model.snapshots.snapshots.map(\.name)
    }

    @Test func aSnapshotKeepsTheEditAndBringsThePhotoBackToIt() async throws {
        let source = SampleLibrarySource(count: 1)
        let model = await openedModel(in: source)
        model.recipe.global.exposure = 0.6
        // Not committed yet: a step of its own before the snapshot.
        let id = try #require(model.createSnapshot())
        #expect(model.history.map(\.name) == ["Exposure"])
        model.renameSnapshot(id, to: "  Warm  ")
        model.renameSnapshot(id, to: " ")
        #expect(names(model) == ["Warm"])

        model.revertToOriginal()
        model.revert(to: .snapshot(id))
        #expect(model.recipe.global.exposure == 0.6 && model.history.last?.name == "Revert to Warm")

        await model.snapshots.waitUntilIdle()
        #expect(try await kept(source, model.assetID) == model.snapshots.snapshots)
        model.close()
        await model.saveChanges()

        let again = await openedModel(in: source)
        #expect(names(again) == ["Warm"] && again.snapshots.snapshots[0].recipe.global.exposure == 0.6)
        again.close()
    }

    @Test func snapshotsAreMadeOfAStepAndNumbered() async throws {
        let source = SampleLibrarySource(count: 1)
        let model = await openedModel(in: source)
        model.recipe.global.exposure = 0.6
        model.commitChange()
        model.recipe.global.contrast = 0.2
        model.commitChange()
        let id = try #require(model.createSnapshot(of: .step(model.history[0].id)))
        model.createSnapshot()
        #expect(names(model) == ["Snapshot 1", "Snapshot 2"])
        #expect(model.snapshots.snapshots[0].recipe.global.contrast == nil)
        model.deleteSnapshot(id)
        model.createSnapshot()
        #expect(names(model) == ["Snapshot 2", "Snapshot 3"])
        model.close()
    }

    @Test func everyChangeIsUndoneEvenOnceThePhotoWasLeft() async throws {
        let source = SampleLibrarySource(count: 2)
        let manager = UndoManager()
        manager.groupsByEvent = false
        func step(_ change: () -> Void) {
            manager.beginUndoGrouping()
            change()
            manager.endUndoGrouping()
        }
        let model = await openedModel(in: source, undoManager: manager)
        var id: EditSnapshot.ID?
        step { id = model.createSnapshot() }
        let snapshot = try #require(id)
        step { model.renameSnapshot(snapshot, to: "Warm") }
        step { model.deleteSnapshot(snapshot) }
        #expect(names(model).isEmpty && manager.undoActionName == "Delete Snapshot")
        model.close()

        // Opened again, the photo shows what the undo of the first model's changes does.
        let again = await openedModel(in: source, undoManager: manager)
        manager.undo()
        #expect(names(again) == ["Warm"] && manager.undoActionName == "Rename Snapshot")
        manager.undo()
        #expect(names(again) == ["Snapshot 1"])
        manager.undo()
        #expect(names(again).isEmpty)
        manager.redo()
        manager.redo()
        #expect(names(again) == ["Warm"])
        await again.snapshots.waitUntilIdle()
        #expect(try await kept(source, again.assetID).map(\.name) == ["Warm"])
        again.close()
    }

    @Test func snapshotsThatCanNotBeReadAreNotWrittenOver() async throws {
        let source = SampleLibrarySource(count: 1)
        let unreadable = Data(#"{"entries": "?"}"#.utf8)
        try await source.saveSnapshotData(unreadable, for: source.assets[0])
        let model = await openedModel(in: source)
        #expect(model.errorMessage != nil && !model.snapshots.isReady)
        #expect(model.createSnapshot() == nil)
        await model.snapshots.waitUntilIdle()
        #expect(try await source.snapshotData(for: source.assets[0]) == unreadable)
        model.close()
    }

    @Test func aCopyIsMadeFromAVersionAndThePhotoIsLeftAsItIs() async throws {
        let source = SampleLibrarySource(count: 1)
        let model = await openedModel(in: source)
        let original = try #require(model.openingEntry)
        model.recipe.global.exposure = 0.6
        let id = try #require(model.createSnapshot())
        model.recipe.global.exposure = 1
        model.commitChange()

        await model.duplicatePhoto(from: .snapshot(id))
        #expect(model.errorMessage == nil && !model.isDuplicating && source.assets.count == 2)
        let copy = try #require(source.assets.first { $0.id != model.assetID })
        let recipe = try await EditRecipe(jsonData: #require(source.recipeData(for: copy)))
        #expect(recipe.global.exposure == 0.6 && copy.hasEdit)
        #expect(try await kept(source, copy.id).count == 1, "the copy takes the snapshots along")
        #expect(model.recipe.global.exposure == 1)

        // From the photo without any edit: a copy without one.
        await model.duplicatePhoto(from: .step(original.id))
        let plain = try #require(source.assets.first { $0.id != model.assetID && $0.id != copy.id })
        #expect(!plain.hasEdit)
        #expect(await source.recipeData(for: plain) == nil)
        model.close()
    }

    /// The masks of a version the edit no longer has are computed to show it, once.
    @Test func previewingAVersionComputesItsMasksAndLeavesTheEditAlone() async throws {
        let source = SampleLibrarySource(count: 1)
        let model = await openedModel(in: source)
        final nonisolated class Counter: @unchecked Sendable {
            // Only touched through the lock.
            private let lock = NSLock()
            private var value = 0
            var count: Int {
                lock.withLock { value }
            }

            func add() {
                lock.withLock { value += 1 }
            }
        }
        let resolved = Counter()
        model.resolveMask = { _, reference in
            resolved.add()
            return CIImage(color: .white).cropped(to: reference.extent)
        }
        let step = try #require(model.openingEntry)
        var masked = EditRecipe.identity
        masked.layers.append(AdjustmentLayer(mask: Mask(components: [MaskComponent(operation: .add, kind: .sky)]), adjustments: AdjustmentSet(exposure: 1)))
        model.snapshots.perform(.add(EditSnapshot(name: "Sky", recipe: masked)), named: "New Snapshot", undoManager: nil)
        let id = model.snapshots.snapshots[0].id

        model.preview(.snapshot(id))
        await eventually { resolved.count == 1 }
        #expect(resolved.count == 1)
        // Let the masks land before going over the list again.
        try await Task.sleep(for: .milliseconds(50))
        model.preview(.step(step.id))
        model.preview(.snapshot(id))
        try await Task.sleep(for: .milliseconds(50))
        #expect(resolved.count == 1, "kept from the first time")
        #expect(model.recipe.isIdentity && model.history.isEmpty)
        model.deleteSnapshot(id)
        model.close()
    }

    @Test func snapshotsReadBackAsWrittenThroughASidecar() throws {
        var recipe = EditRecipe(exposure: 0.1)
        recipe.retouches = [Retouch(points: [UnitPoint2D(x: 0.1, y: 0.2), UnitPoint2D(x: 0.3, y: 0.7)], radius: 0.02)]
        let snapshots = [EditSnapshot(name: "A", recipe: recipe), EditSnapshot(name: "B", recipe: recipe)]
        let sidecar = try Sidecar(snapshotData: EditSnapshot.data(for: snapshots))
        let read = try Sidecar(data: sidecar.jsonData())
        #expect(try EditSnapshot.snapshots(from: read.snapshotData) == snapshots)
        #expect(try EditSnapshot.data(for: []) == nil)
    }
}
