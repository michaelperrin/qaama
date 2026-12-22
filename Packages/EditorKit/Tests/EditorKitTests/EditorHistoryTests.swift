import CoreGraphics
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import LibraryKit
import Testing
import UniformTypeIdentifiers

/// The history the History tab lists: one entry per undoable step, and the way back to any of them.
@MainActor
struct EditorHistoryTests {
    /// A small mid-gray photo.
    private func makeImage() throws -> URL {
        let width = 32, height = 16
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func openedModel(recipeData: Data? = nil, history: EditHistoryStore? = nil) async throws -> (EditorModel, URL) {
        let url = try makeImage()
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url, recipeData: recipeData), renderer: nil, history: history)
        await model.open()
        return (model, url)
    }

    /// Waits for what a write started by the undo manager leaves in the store.
    private func settled(_ store: EditHistoryStore, _ id: String, count: Int) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while await store.entries(for: id).count != count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func makeStore() -> (EditHistoryStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)", isDirectory: true)
        return (EditHistoryStore(directory: directory), directory)
    }

    @Test func everyCommittedStepIsListedWithItsNameAndItsRecipe() async throws {
        let (model, url) = try await openedModel()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(model.history.isEmpty)
        #expect(model.openingEntry?.recipe == .identity && model.currentHistoryEntry == model.openingEntry)

        let start = Date()
        model.recipe.global.exposure = 0.3
        model.recipe.global.exposure = 0.6
        model.commitChange()
        model.recipe.global.contrast = 0.2
        model.commitChange()

        #expect(model.history.map(\.name) == ["Exposure", "Contrast"])
        #expect(model.history[0].recipe.global.exposure == 0.6 && model.history[0].recipe.global.contrast == nil)
        #expect(model.history[1].recipe == model.recipe)
        #expect(model.history.allSatisfy { $0.date >= start })
        #expect(model.currentHistoryEntry == model.history.last)
        model.close()
    }

    @Test func undoTakesAStepOffTheListAndRedoPutsItBackAsItWas() async throws {
        let (model, url) = try await openedModel()
        defer { try? FileManager.default.removeItem(at: url) }
        model.recipe.global.exposure = 0.6
        model.commitChange()
        model.recipe.global.contrast = 0.2
        model.commitChange()
        let contrast = model.history[1]

        model.undo()
        #expect(model.history.map(\.name) == ["Exposure"])
        model.redo()
        #expect(model.history.last == contrast, "same step, same date")

        // A new step after an undo drops what was undone.
        model.undo()
        model.recipe.global.saturation = -0.5
        model.commitChange()
        #expect(model.history.map(\.name) == ["Exposure", "Saturation"])
        model.redo()
        #expect(model.history.count == 2)
        model.close()
    }

    @Test func revertingToAStepAddsAStepAndKeepsTheOnesMadeSince() async throws {
        let (model, url) = try await openedModel()
        defer { try? FileManager.default.removeItem(at: url) }
        model.recipe.global.exposure = 0.6
        model.commitChange()
        model.recipe.global.contrast = 0.2
        model.commitChange()
        let edited = model.recipe

        model.revert(to: .step(model.history[0].id))
        #expect(model.recipe.global.exposure == 0.6 && model.recipe.global.contrast == nil)
        #expect(model.history.map(\.name) == ["Exposure", "Contrast", "Revert to Exposure"])

        // Undo goes back to where the photo was.
        model.undo()
        #expect(model.recipe == edited)

        // The photo as it was opened is a step to go back to as well.
        let opening = try #require(model.openingEntry)
        model.revert(to: .step(opening.id))
        #expect(model.recipe.isIdentity && model.history.last?.name == "Revert to Original")

        // Going back to a way back keeps its name, and to the step the photo is at does nothing.
        model.revert(to: .step(model.history[1].id))
        let wayBack = try #require(model.history.first { $0.name == "Revert to Original" })
        model.revert(to: .step(wayBack.id))
        #expect(model.history.last?.name == "Revert to Original")
        let count = model.history.count
        model.revert(to: .step(wayBack.id))
        #expect(model.history.count == count)
        model.close()
    }

    @Test func aChangeNotYetCommittedIsItsOwnStepBeforeTheWayBack() async throws {
        let (model, url) = try await openedModel()
        defer { try? FileManager.default.removeItem(at: url) }
        model.recipe.global.exposure = 0.6
        model.commitChange()
        model.recipe.global.contrast = 0.2

        model.revert(to: .step(model.history[0].id))
        #expect(model.history.map(\.name) == ["Exposure", "Contrast", "Revert to Exposure"])
        model.close()
    }

    @Test func previewingAStepLeavesTheEditAlone() async throws {
        let (model, url) = try await openedModel()
        defer { try? FileManager.default.removeItem(at: url) }
        model.recipe.global.exposure = 2
        model.commitChange()
        let edited = try await model.renderJPEG()
        let opening = try #require(model.openingEntry)

        model.preview(.step(opening.id))
        #expect(model.recipe.global.exposure == 2 && model.history.count == 1)
        // What is saved and exported is the edit, not the step being looked at.
        #expect(try await model.renderJPEG() == edited)
        model.preview(nil)
        #expect(model.history.count == 1)
        model.close()
    }

    // MARK: - Amounts and merging

    @Test func aStepThatMovesOneSliderSaysFromWhereToWhere() async throws {
        let (model, url) = try await openedModel()
        defer { try? FileManager.default.removeItem(at: url) }
        model.recipe.global.exposure = 0.35
        model.commitChange()
        model.recipe.global.exposure = 0.8
        model.commitChange()
        #expect(model.history.map(\.values) == [.init(from: 0, to: 0.35), .init(from: 0.35, to: 0.8)])

        // Two sliders at once, a switch, a named operation: no single amount to show.
        model.recipe.global.contrast = 0.2
        model.recipe.global.saturation = 0.1
        model.commitChange()
        model.recipe.global.setEnabled(false, for: .light)
        model.commitChange()
        model.recipe.global.exposure = nil
        model.commitChange(named: "Apply Preset")
        #expect(model.history.suffix(3).allSatisfy { $0.values == nil })
        model.close()
    }

    @Test func stepsOfTheSameSliderInARowAreListedAsOne() async throws {
        let (model, url) = try await openedModel()
        defer { try? FileManager.default.removeItem(at: url) }
        for exposure in [0.2, 0.5, 0.8] {
            model.recipe.global.exposure = exposure
            model.commitChange()
        }
        model.recipe.global.contrast = 0.2
        model.commitChange()
        model.recipe.global.exposure = 1
        model.commitChange()

        let log = model.historyLog
        #expect(log.map(\.name) == ["Original", "Exposure", "Contrast", "Exposure"])
        #expect(log[1].values == .init(from: 0, to: 0.8) && log[1].recipe.global.exposure == 0.8)
        #expect(log[1].id == model.history[2].id, "the step kept is the last of the run")
        #expect(log[3].values == .init(from: 0.8, to: 1))
        // Undo still goes one gesture at a time.
        #expect(model.history.count == 5)
        model.close()
    }

    @Test func theSameSliderOfAnotherLayerIsNotMerged() {
        var masked = EditRecipe.identity
        masked.layers.append(AdjustmentLayer(mask: Mask()))
        var first = masked
        first.global.exposure = 0.5
        var second = first
        second.layers[1].adjustments.exposure = 0.3
        #expect(EditActionName.amountChange(from: first, to: second) == .init(from: 0, to: 0.3))
        let entries = [
            EditHistoryEntry(name: "Exposure", values: .init(from: 0, to: 0.5), recipe: first),
            EditHistoryEntry(name: "Exposure", values: .init(from: 0, to: 0.3), recipe: second),
        ]
        #expect(EditHistoryLog.merged(entries).count == 2)
    }

    // MARK: - Kept from one session to the next

    @Test func theHistoryIsKeptAndContinuedByTheNextSession() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)

        let first = EditorModel(assetID: "stub", source: source, renderer: nil, history: store)
        await first.open()
        first.recipe.global.exposure = 0.6
        first.commitChange()
        first.recipe.global.contrast = 0.2
        first.commitChange()
        first.undo()
        first.close()
        await first.saveChanges()
        #expect(await store.entries(for: "stub").map(\.name) == ["Original", "Exposure"], "an undone step is not kept")

        let second = EditorModel(assetID: "stub", source: source, renderer: nil, history: store)
        await second.open()
        await eventually { !second.keptHistory.isEmpty }
        #expect(second.historyLog.map(\.name) == ["Original", "Exposure"])
        #expect(second.currentHistoryEntry?.name == "Exposure", "the photo opens at the last step kept")

        // A step of an earlier session is one to go back to.
        let original = try #require(second.keptHistory.first)
        second.revert(to: .step(original.id))
        #expect(second.recipe.isIdentity)
        second.close()
        await second.saveChanges()
        #expect(await store.entries(for: "stub").map(\.name) == ["Original", "Exposure", "Revert to Original"])
    }

    @Test func aPhotoWhoseEditIsNotTheLastStepKeptStartsAgainFromWhatItIs() {
        let edit = EditRecipe(exposure: 0.6)
        let kept = [EditHistoryEntry(name: "Exposure", recipe: edit)]
        #expect(EditHistoryLog.starting(kept, at: edit) == kept)
        let elsewhere = EditHistoryLog.starting(kept, at: EditRecipe(exposure: 1))
        #expect(elsewhere.map(\.name) == ["Exposure", "Opened Photo"] && elsewhere.last?.recipe.global.exposure == 1)
        #expect(EditHistoryLog.starting([], at: .identity).map(\.name) == ["Original"])
        // A photo without an edit is read with a layer of its own each time: still the same photo.
        let reverted = [EditHistoryEntry(name: "Revert to Original", recipe: EditRecipe())]
        #expect(EditHistoryLog.starting(reverted, at: EditRecipe()) == reverted)
    }

    @Test func theStoreKeepsTheNewestStepsAndForgetsAnEmptyHistory() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let entries = (0 ..< EditHistoryLog.keptCount + 5).map { EditHistoryEntry(name: "Step \($0)", recipe: EditRecipe(exposure: Double($0))) }
        // A Photos identifier, slashes included.
        let id = "8A7C/L0/001"
        await store.write(entries, for: id)
        let kept = await store.entries(for: id)
        #expect(kept.count == EditHistoryLog.keptCount && kept.last == entries.last && kept.first?.name == "Step 5")

        await store.remove(entries[10].id, for: id)
        #expect(await store.entries(for: id).count == EditHistoryLog.keptCount - 1)
        await store.write([], for: id)
        #expect(await store.entries(for: id).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    // MARK: - From the grid

    @Test func aBatchEditIsAStepOfEachPhotoAndItsUndoTakesItBackOut() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = SampleLibrarySource(count: 2)
        let edited = source.assets[0], untouched = source.assets[1]
        let recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 0.8))
        try await source.saveEdit(EditingOutput(recipeData: recipe.jsonData(), renderedJPEG: Data()), for: edited)

        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        try await BatchEditing.apply(.rotateRight, to: [edited, untouched], in: source, undoManager: manager, history: store)
        manager.endUndoGrouping()
        // Each history starts from what the photo was, so there is a way back from the grid's step.
        #expect(await store.entries(for: edited.id).map(\.name) == ["Opened Photo", "Rotate Right"])
        #expect(await store.entries(for: untouched.id).map(\.name) == ["Original", "Rotate Right"])
        #expect(await store.entries(for: edited.id).last?.recipe.geometry?.quarterTurns == 1)

        manager.undo()
        await settled(store, edited.id, count: 1)
        await settled(store, untouched.id, count: 1)
        #expect(await store.entries(for: edited.id).map(\.name) == ["Opened Photo"])
        manager.redo()
        await settled(store, untouched.id, count: 2)
        #expect(await store.entries(for: untouched.id).map(\.name) == ["Original", "Rotate Right"])
        manager.undo()
        await settled(store, untouched.id, count: 1)
        #expect(await store.entries(for: untouched.id).map(\.name) == ["Original"])
    }

    /// Each step holds the whole recipe, and a recipe every path painted so far: written whole,
    /// 200 steps of 150 points each were 136 MB of JSON, 40 MB compressed, in 11 s (measured on
    /// 2026-12-17, Debug). With each path written once, 415 KB in 130 ms.
    @Test func aHistoryOfBrushStrokesWritesEachPathOnce() throws {
        var recipe = EditRecipe.identity
        var brush = BrushMask()
        recipe.layers.append(AdjustmentLayer(mask: Mask(components: [MaskComponent(operation: .add, kind: .brush(brush))])))
        var steps: [EditHistoryEntry] = []
        for step in 0 ..< 50 {
            let points = (0 ..< 100).map { UnitPoint2D(x: Double.random(in: 0 ... 1), y: Double(step * 100 + $0) / 5000) }
            brush.strokes.append(BrushMask.Stroke(points: points, radius: 0.03))
            recipe.layers[1].mask?.components[0].kind = .brush(brush)
            recipe.retouches.append(Retouch(points: points.reversed(), radius: 0.02))
            steps.append(EditHistoryEntry(name: "Brush Stroke", recipe: recipe))
        }
        let file = try EditHistoryStore.encode(steps)
        #expect(try EditHistoryStore.decode(file) == steps, "read back as written, paths included")
        // The last recipe alone holds every path: the file of all fifty steps weighs no more than a few of it.
        let whole = try recipe.jsonData().count
        #expect(file.count < whole * 2, "\(file.count) bytes for a last recipe of \(whole)")
        // A recipe alone is still written whole, as a sidecar holds it.
        #expect(try EditRecipe(jsonData: recipe.jsonData()) == recipe)
    }
}
