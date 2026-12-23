import CoreGraphics
import CoreImage
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import ImageIOKit
import LibraryKit
import RenderEngine
import Testing
import UniformTypeIdentifiers

/// A library source with one photo on disk, recording what the editor asks of it.
@Observable
final class StubSource: LibrarySource {
    let displayName = "Stub"
    var assets: AssetCollection
    let capabilities: Set<LibraryCapability> = [.rating, .flag, .keywords]
    let queryCapabilities: Set<QueryCapability> = []
    var query = LibraryQuery.default
    let imageURL: URL
    var recipeData: Data?
    var savedOutputs: [EditingOutput] = []
    var ratings: [Int] = []
    var endedEditing = false
    /// Photos the editor asked the editing input of, and released, in order.
    var inputRequests: [String] = []
    var endedIDs: [String] = []
    /// What happened to the photos, in order: "save <id>" and "end <id>".
    var events: [String] = []
    /// Recipes saved, per photo: reading a photo again gives its own.
    var savedRecipes: [String: Data] = [:]
    /// How long a save takes.
    var saveDuration: Duration = .zero
    /// Photos whose editing input can't be read.
    var unreadableIDs: Set<String> = []
    /// Photos whose original never comes (iCloud on a poor connection), and those given up on.
    var awaitedIDs: Set<String> = []
    var cancelledIDs: [String] = []

    /// `count` photos sharing the one file: "stub", then "stub-1", "stub-2"…
    init(imageURL: URL, recipeData: Data? = nil, count: Int = 1) {
        self.imageURL = imageURL
        self.recipeData = recipeData
        assets = AssetCollection((0 ..< count).map { index in
            LibraryAsset(id: index == 0 ? "stub" : "stub-\(index)", pixelWidth: 32, pixelHeight: 16, creationDate: nil, isFavorite: false)
        })
    }

    func asset(id: LibraryAsset.ID) -> LibraryAsset? {
        assets.first { $0.id == id }
    }

    func originalFileName(for _: LibraryAsset) -> String? {
        imageURL.lastPathComponent
    }

    func load() async {}
    func thumbnail(for _: LibraryAsset, pixelSize _: CGSize, fit _: ThumbnailFit) async -> CGImage? {
        nil
    }

    func fullSizeImage(for _: LibraryAsset) async -> CGImage? {
        nil
    }

    func setRating(_ rating: Int, for _: LibraryAsset) async throws {
        ratings.append(rating)
    }

    func setFlag(_: ItemFlag, for _: LibraryAsset) async throws {}
    func setKeywords(_: [String], for _: LibraryAsset) async throws {}

    func editingInput(for asset: LibraryAsset) async throws -> EditingInput {
        inputRequests.append(asset.id)
        if unreadableIDs.contains(asset.id) {
            throw LibrarySourceError.assetUnavailable
        }
        if awaitedIDs.contains(asset.id) {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                cancelledIDs.append(asset.id)
                throw error
            }
        }
        return EditingInput(imageURL: imageURL, recipeData: savedRecipes[asset.id] ?? recipeData)
    }

    func saveEdit(_ output: EditingOutput, for asset: LibraryAsset) async throws {
        if saveDuration > .zero {
            try await Task.sleep(for: saveDuration)
        }
        savedOutputs.append(output)
        savedRecipes[asset.id] = output.recipeData
        events.append("save \(asset.id)")
    }

    func endEditing(_ asset: LibraryAsset) {
        endedEditing = true
        endedIDs.append(asset.id)
        events.append("end \(asset.id)")
    }
}

/// Waits, a few seconds at most, for what the model or the session finishes in tasks of its own.
@MainActor
func eventually(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
struct EditorModelTests {
    private func makeImage() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editor-\(UUID().uuidString).png")
        let context = CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test func opensTheOriginalAndTheSavedRecipe() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = EditRecipe(exposure: 0.5)
        let source = try StubSource(imageURL: url, recipeData: saved.jsonData())
        let model = EditorModel(assetID: "stub", source: source, renderer: nil)

        await model.open()
        #expect(model.isOpen && model.sourceImage?.pixelSize == CGSize(width: 32, height: 16))
        #expect(model.recipe == saved && model.savedRecipe == saved && !model.hasUnsavedChanges)
        #expect(model.baseName.hasPrefix("editor-"))
        #expect(model.fileName == "\(model.baseName).png", "the name the grid shows, extension included")
        #expect(model.isEdited, "a saved edit is something to compare with the original")

        model.recipe = .identity
        #expect(!model.isEdited)
        model.recipe = saved
        #expect(model.isEdited)
        #expect(model.errorMessage == nil)

        model.close()
        await eventually { source.endedEditing }
        #expect(source.endedEditing)
        // Nothing was changed, so nothing was written.
        #expect(source.savedOutputs.isEmpty)
    }

    @Test func savesRenderedEditsAndResets() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil)
        await model.open()

        model.recipe.global.exposure = 1
        model.commitChange()
        #expect(model.hasUnsavedChanges)
        await model.saveChanges()
        #expect(!model.hasUnsavedChanges)
        let output = try #require(source.savedOutputs.last)
        #expect(!output.isReset && !output.renderedJPEG.isEmpty)
        #expect(try EditRecipe(jsonData: output.recipeData).global.exposure == 1)

        // Already stored: saving again writes nothing.
        await model.saveChanges()
        #expect(source.savedOutputs.count == 1)

        model.revertToOriginal()
        await model.saveChanges()
        #expect(source.savedOutputs.last?.isReset == true)
    }

    @Test func aCommittedChangeIsSavedByItselfAndChangesInQuickSuccessionOnce() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil, autosaveDelay: .milliseconds(100))
        await model.open()

        for step in 1 ... 3 {
            model.recipe.global.exposure = Double(step) / 10
            model.commitChange()
        }
        #expect(source.savedOutputs.isEmpty)
        await eventually { !model.hasUnsavedChanges }
        #expect(source.savedOutputs.count == 1)
        #expect(try EditRecipe(jsonData: #require(source.savedOutputs.last).recipeData).global.exposure == 0.3)

        // An undo is a change like any other.
        model.undo()
        await eventually { !model.hasUnsavedChanges }
        #expect(try EditRecipe(jsonData: #require(source.savedOutputs.last).recipeData).global.exposure == 0.2)
    }

    @Test func aGestureInProgressIsNeverSaved() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil, autosaveDelay: .zero)
        await model.open()

        model.recipe.global.exposure = 0.5
        model.commitChange()
        // The slider is being dragged: the recipe runs ahead of the last committed change.
        model.recipe.global.exposure = 0.8
        await model.saveChanges()
        #expect(source.savedOutputs.count == 1)
        #expect(try EditRecipe(jsonData: #require(source.savedOutputs.last).recipeData).global.exposure == 0.5)
    }

    @Test func closingSavesTheLastChangeBeforeReleasingThePhoto() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)
        source.saveDuration = .milliseconds(50)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil, autosaveDelay: .seconds(60))
        await model.open()

        model.recipe.global.exposure = 1
        model.commitChange()
        model.close()
        await eventually { source.endedEditing }
        #expect(source.events == ["save stub", "end stub"])
        #expect(!model.hasUnsavedChanges)
    }

    @Test func quittingWritesWhatIsWaitingInEveryModel() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url, count: 2)
        let saves = EditorSaves()
        let open = EditorModel(assetID: "stub", source: source, renderer: nil, autosaveDelay: .seconds(60), saves: saves)
        let untouched = EditorModel(assetID: "stub-1", source: source, renderer: nil, autosaveDelay: .seconds(60), saves: saves)
        await open.open()
        await untouched.open()
        #expect(!saves.hasPending)

        open.recipe.global.exposure = 1
        open.commitChange()
        #expect(saves.hasPending)
        await saves.saveAll()
        #expect(!saves.hasPending)
        #expect(source.events == ["save stub"])
    }

    /// A 64 × 64 gray image where every pixel is pushed toward a color of its own.
    private func makeSpeckledImage() throws -> URL {
        let side = 64
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for index in 0 ..< side * side {
            for channel in 0 ..< 3 {
                var hash = UInt32(truncatingIfNeeded: index &* 73_856_093 ^ channel &* 83_492_791)
                hash ^= hash >> 13
                hash = hash &* 1_274_126_177
                hash ^= hash >> 16
                bytes[index * 4 + channel] = UInt8(88 + Int(hash % 81))
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("speckled-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// How far from gray the middle of a JPEG is, on average, in 8-bit levels.
    private func colorfulness(of jpeg: Data) throws -> Double {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let context = try #require(CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: -16, y: -16, width: image.width, height: image.height))
        var total = 0
        for index in 0 ..< side * side {
            total += abs(Int(pixels[index * 4]) - Int(pixels[index * 4 + 1])) + abs(Int(pixels[index * 4 + 1]) - Int(pixels[index * 4 + 2]))
        }
        return Double(total) / Double(side * side)
    }

    @Test func noiseReductionIsPartOfTheSavedRenderAndOfTheUndoHistory() async throws {
        let url = try makeSpeckledImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil)
        let undoManager = UndoManager()
        model.undoManager = undoManager
        await model.open()
        #expect(model.sourceImage?.defaultDenoise == DenoiseAmounts.none, "an image that isn't RAW starts without any")
        let speckled = try await colorfulness(of: model.renderJPEG())

        model.recipe.global.denoise = Denoise(color: 0.6)
        model.recipe.global.denoise = Denoise(color: 1)
        model.commitChange()
        #expect(undoManager.undoActionName == "Color Noise Reduction" && model.hasUnsavedChanges)
        let cleaned = try await colorfulness(of: model.renderJPEG())
        #expect(cleaned < speckled * 0.4)

        // Switched off, the group keeps its amounts and the photo gets its noise back.
        model.recipe.global.setEnabled(false, for: .denoise)
        model.commitChange()
        #expect(try await colorfulness(of: model.renderJPEG()) > speckled * 0.9)
        undoManager.undo()
        undoManager.undo()
        #expect(model.recipe.global.denoise == nil && model.recipe.isIdentity)
        model.close()
    }

    @Test func undoAndRedoFollowCommittedGestures() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        await model.open()
        #expect(!model.canUndo)

        // A slider drags through several values, then the gesture ends: one undo step.
        model.recipe.global.exposure = 0.3
        model.recipe.global.exposure = 0.6
        model.commitChange()
        model.recipe.global.contrast = 0.2
        model.commitChange()
        #expect(model.undoStack.count == 2)

        model.undo()
        #expect(model.recipe.global.contrast == nil && model.recipe.global.exposure == 0.6)
        model.undo()
        #expect(model.recipe.isIdentity && !model.canUndo && model.canRedo)
        model.redo()
        #expect(model.recipe.global.exposure == 0.6)

        // A new change after an undo drops the redo history.
        model.recipe.global.saturation = -0.5
        model.commitChange()
        #expect(!model.canRedo)
    }

    @Test func switchingAGroupOffIsOneUndoStepAndKeepsItsValues() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        await model.open()
        model.adjustments.exposure = 0.6
        model.commitChange()

        // What the inspector's switch does.
        model.adjustments.setEnabled(false, for: .light)
        model.commitChange()
        #expect(model.undoStack.count == 2)
        #expect(model.adjustments.exposure == 0.6 && !model.adjustments.isEnabled(.light))
        #expect(model.recipe.isIdentity, "with its only group off, the photo shows as the original")

        model.undo()
        #expect(model.adjustments.isEnabled(.light) && model.adjustments.exposure == 0.6 && !model.recipe.isIdentity)
        model.redo()
        #expect(!model.adjustments.isEnabled(.light) && model.adjustments.exposure == 0.6)
    }

    @Test func resetsTakeAwayACardTheAdjustmentsOrEverything() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        await model.open()
        defer { model.close() }
        func step(_ change: () -> Void) {
            manager.beginUndoGrouping()
            change()
            manager.endUndoGrouping()
        }

        step {
            model.recipe.global = AdjustmentSet(temperature: 0.2, exposure: 1, contrast: 0.3)
            model.recipe.layers.append(AdjustmentLayer(mask: Mask(.sky), adjustments: AdjustmentSet(saturation: 0.4)))
            model.recipe.geometry = Geometry(quarterTurns: 1)
            model.commitChange()
        }

        // A card, on the layer being edited only.
        step { model.reset(.group(.light)) }
        #expect(manager.undoActionName == "Reset Light")
        #expect(model.recipe.global.exposure == nil && model.recipe.global.contrast == nil && model.recipe.global.temperature == 0.2)
        #expect(model.recipe.layers.count == 2 && !model.inspector.touched.contains(.group(.light)))

        // The adjustments: every layer, the crop stays.
        model.selectedLayerID = model.recipe.layers[1].id
        step { model.resetAdjustments() }
        #expect(manager.undoActionName == "Reset Adjustments")
        #expect(!model.recipe.hasAdjustments && model.recipe.geometry?.quarterTurns == 1 && model.selectedLayerID == nil)

        // Everything.
        step { model.revertToOriginal() }
        #expect(manager.undoActionName == "Revert to Original" && model.recipe.isIdentity)

        manager.undo()
        manager.undo()
        #expect(model.recipe.layers.count == 2 && model.recipe.global.temperature == 0.2 && model.recipe.geometry?.quarterTurns == 1)
    }

    @Test func undoManagerDrivesTheSameHistory() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        await model.open()

        manager.beginUndoGrouping()
        model.recipe.global.exposure = 1
        model.commitChange()
        manager.endUndoGrouping()
        #expect(manager.canUndo && manager.undoActionName == "Exposure")

        manager.undo()
        #expect(model.recipe.isIdentity && manager.canRedo && !model.canUndo)
        manager.redo()
        #expect(model.recipe.global.exposure == 1 && manager.canUndo)

        model.close()
        #expect(!manager.canUndo)
    }

    @Test func readsMetadataAndComputesAHistogram() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        await model.open()
        #expect(model.metadata?.pixelWidth == 32 && model.metadata?.pixelHeight == 16)
        for _ in 0 ..< 100 where model.histogram == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let histogram = try #require(model.histogram)
        #expect(histogram.luminance.max() == 1)
    }

    @Test func handedOverInfoShowsUntilThePhotosOwnIsRead() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        #expect(model.metadata == nil && !model.keywordsAreKnown)

        model.seedInfo(fileName: "as-listed.jpg", metadata: ImageMetadata(pixelWidth: 640, pixelHeight: 480, cameraModel: "Handed over"),
                       keywords: ["beach"])
        #expect(model.fileName == "as-listed.jpg")
        #expect(model.metadata?.cameraModel == "Handed over")
        #expect(model.keywords == ["beach"] && model.keywordsAreKnown, "shown, and editable, before the photo is open")

        await model.open()
        #expect(model.metadata?.pixelWidth == 32, "the header of the file itself once read")
        #expect(model.metadata?.cameraModel == nil)
        #expect(model.keywordsAreKnown)
    }

    @Test func keywordsChangedBeforeThePhotoIsOpenAreKept() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        model.seedInfo(fileName: nil, metadata: nil, keywords: ["beach"])
        await model.setKeywords(["beach", "summer"])
        await model.open()
        #expect(model.keywords == ["beach", "summer"], "not replaced by those read before the change")
    }

    @Test func aHandedOverHistogramStandsUntilThePhotoSettles() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let flat = [Float](repeating: 0.5, count: Histogram.binCount)
        let seed = Histogram(red: flat, green: flat, blue: flat)

        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        model.seedHistogram(seed)
        await model.open()
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.histogram == seed, "not computed again while the photo opens")

        model.settle()
        for _ in 0 ..< 100 where model.histogram == seed {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.histogram != seed, "the edit's own once settled")
        #expect(model.histogram?.luminance.max() == 1)

        // A change before settling ends the seed too.
        let changed = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        changed.seedHistogram(seed)
        await changed.open()
        changed.recipe.global.exposure = 1
        for _ in 0 ..< 100 where changed.histogram == seed {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(changed.histogram != seed)
    }

    @Test func aZoneNoLongerClippedStaysHighlightedOnlyIfSwitchedOn() async throws {
        // Half black, half white: both ends are clipped.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editor-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 16, y: 0, width: 16, height: 16))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))

        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        await model.open()
        for _ in 0 ..< 100 where model.histogram == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.histogram?.clipping == [.shadows, .highlights])
        model.clippingHighlight.hovered = [.shadows, .highlights]

        // Darkened, the white half is gray: its triangle goes, and the pointer's highlight with it.
        model.adjustments.exposure = -2
        model.commitChange()
        for _ in 0 ..< 100 where model.histogram?.clipping != [.shadows] {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.histogram?.clipping == [.shadows])
        #expect(model.clippingHighlight.hovered == [.shadows])

        // Switched on by a click, it stays for the whites that further edits may bring back.
        model.clippingHighlight = ClippingHighlight(pinned: [.highlights], hovered: [.highlights])
        model.adjustments.exposure = -2.5
        model.commitChange()
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.clippingHighlight == ClippingHighlight(pinned: [.highlights]))
    }

    /// A 32 x 16 image, the left half red and the right half blue.
    private func makeTwoColorImage() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editor-\(UUID().uuidString).png")
        let context = CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 16, y: 0, width: 16, height: 16))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test func theHueHistogramShowsWhatEntersTheColorMixer() async throws {
        let url = try makeTwoColorImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        await model.open()
        for _ in 0 ..< 100 where model.hueHistogram == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let histogram = try #require(model.hueHistogram)
        // Wide windows: the untagged test image goes through color management on its way in.
        func amount(around hue: Int) -> Float {
            (hue - 20 ... hue + 20).map { histogram.bins[($0 + 360) % 360] }.reduce(0, +)
        }
        #expect(amount(around: 0) > 0.5 && amount(around: 240) > 0.5 && amount(around: 120) == 0)

        // Black and white comes after the mixer: the photo turns gray, the mixer still receives colors.
        model.adjustments.monochrome = Monochrome()
        model.adjustments.hsl = HSL(values: [.red: HSLValue(luminance: 0.5)])
        model.commitChange()
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.hueHistogram == histogram)
    }

    @Test func cropModeKeepsGeometryUntilItIsIdentity() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        await model.open()

        model.beginCropping()
        #expect(model.isCropping && model.recipe.geometry == nil)
        model.geometry.crop = UnitRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        model.geometry.angle = 3
        model.endCropping()
        #expect(!model.isCropping && model.recipe.geometry?.angle == 3 && model.canUndo)

        model.apply(.rotateLeft)
        #expect(model.geometry.quarterTurns == 3)
        // The crop frame turned with the picture.
        #expect(abs(model.geometry.crop.x - 0.1) < 1e-9 && abs(model.geometry.crop.y - 0.4) < 1e-9)
        model.apply(.flipVertical)
        #expect(model.geometry.isFlippedHorizontally && model.geometry.quarterTurns == 3)
        model.resetGeometry()
        #expect(model.recipe.geometry == nil)

        // Entering and leaving without touching anything leaves no trace.
        model.beginCropping()
        model.endCropping()
        #expect(model.recipe.geometry == nil)
    }

    @Test func maskedLayersAreEditedThroughTheSelection() {
        let model = EditorModel(assetID: "sample-0", source: SampleLibrarySource(count: 1), renderer: nil)
        #expect(model.editingTargetName == "Whole Photo")
        model.addMaskLayer(.linearGradient(LinearGradientMask()))
        #expect(model.recipe.layers.count == 2 && model.selectedLayerID == model.recipe.layers[1].id)
        #expect(model.editingTargetName == "Linear Gradient" && model.canUndo)

        model.adjustments.exposure = 1
        #expect(model.recipe.layers[1].adjustments.exposure == 1 && model.recipe.global.exposure == nil)
        model.selectedLayerID = nil
        model.adjustments.contrast = 0.5
        #expect(model.recipe.global.contrast == 0.5)

        let layerID = model.recipe.layers[1].id
        model.addComponent(.luminosity(LuminosityRange()), operation: .subtract, toLayer: layerID)
        #expect(model.recipe.layers[1].mask?.components.count == 2)
        model.updateMask(layerID) { $0.isInverted = true; $0.name = "Sky" }
        #expect(model.recipe.layers[1].mask?.displayName == "Sky")

        model.duplicateLayer(layerID, inverted: true)
        #expect(model.recipe.layers.count == 3 && model.recipe.layers[2].mask?.isInverted == false)
        #expect(model.recipe.layers[2].mask?.displayName == "Sky (inverted)")

        model.removeLayer(model.recipe.layers[2].id)
        model.removeLayer(layerID)
        #expect(model.recipe.layers.count == 1 && model.selectedLayerID == nil)
        model.removeLayer(model.recipe.layers[0].id)
        #expect(model.recipe.layers.count == 1, "the global layer can't be removed")
    }

    @Test func brushStrokesGoIntoTheSelectedLayer() {
        let model = EditorModel(assetID: "sample-0", source: SampleLibrarySource(count: 1), renderer: nil)
        model.startBrush()
        #expect(model.recipe.layers.count == 2 && model.brushTool != nil && model.isEditingMask)
        model.beginStroke(at: UnitPoint2D(x: 0.1, y: 0.1))
        model.extendStroke(to: UnitPoint2D(x: 0.2, y: 0.2))
        model.extendStroke(to: UnitPoint2D(x: 0.3, y: 0.3))
        model.endStroke()
        guard case let .brush(brush)? = model.recipe.layers[1].mask?.components.first?.kind else {
            Issue.record("no brush component")
            return
        }
        #expect(brush.strokes.count == 1 && brush.strokes[0].points.count == 3)

        model.brushTool?.erases = true
        model.beginStroke(at: UnitPoint2D(x: 0.5, y: 0.5))
        model.endStroke()
        guard case let .brush(brush2)? = model.recipe.layers[1].mask?.components.first?.kind else { return }
        #expect(brush2.strokes.count == 2 && brush2.strokes[1].erases)

        // Cropped photo: a displayed point maps into the uncropped reference frame and back.
        model.recipe.geometry = Geometry(crop: UnitRect(x: 0.5, y: 0, width: 0.5, height: 1))
        let reference = model.referencePoint(fromDisplayed: UnitPoint2D(x: 0.5, y: 0.5))
        #expect(abs(reference.x - 0.75) < 0.0001 && reference.y == 0.5)
        let back = model.displayedPoint(fromReference: reference)
        #expect(abs(back.x - 0.5) < 0.0001)
    }

    @Test func unsupportedRecipeOpensTheOriginal() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url, recipeData: Data(#"{"version":1,"exposure":1}"#.utf8))
        let model = EditorModel(assetID: "stub", source: source, renderer: nil)
        await model.open()
        #expect(model.isOpen && model.recipe.isIdentity)
        #expect(model.errorMessage?.contains("unsupported") == true)
        // Read and dismissed by the user: gone until the next problem.
        model.dismissError()
        #expect(model.errorMessage == nil)
    }

    @Test func ratingIsUndoableThroughTheManager() async throws {
        let source = SampleLibrarySource(count: 1)
        let model = EditorModel(assetID: "sample-0", source: source, renderer: nil)
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        let original = try #require(source.asset(id: "sample-0")?.rating)

        manager.beginUndoGrouping()
        await model.setRating(original == 5 ? 1 : 5)
        manager.endUndoGrouping()
        #expect(source.asset(id: "sample-0")?.rating != original)
        #expect(manager.canUndo && manager.undoActionName == "Rating")

        manager.undo()
        for _ in 0 ..< 100 where source.asset(id: "sample-0")?.rating != original {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(source.asset(id: "sample-0")?.rating == original)
    }

    @Test func decisionsMadeInTheEditorStayUndoableOnceItMovesToAnotherPhoto() async throws {
        let source = SampleLibrarySource(count: 2)
        let manager = UndoManager()
        manager.groupsByEvent = false
        let model = EditorModel(assetID: "sample-0", source: source, renderer: nil)
        model.undoManager = manager
        let original = try #require(source.asset(id: "sample-0")?.flag)
        let flag: ItemFlag = original == .picked ? .rejected : .picked
        let keywords = try #require(source.asset(id: "sample-0")?.keywords)

        manager.beginUndoGrouping()
        await model.setFlag(flag)
        manager.endUndoGrouping()
        manager.beginUndoGrouping()
        await model.setKeywords(["north"])
        manager.endUndoGrouping()
        #expect(source.asset(id: "sample-0")?.flag == flag)
        // The session closes the model of the photo it leaves.
        model.close()
        #expect(manager.undoActionName == "Keywords")

        manager.undo()
        await eventually { source.asset(id: "sample-0")?.keywords != ["north"] }
        #expect(source.asset(id: "sample-0")?.keywords == keywords)
        #expect(model.keywords == keywords, "the bar follows an undo of its keywords")
        manager.undo()
        await eventually { source.asset(id: "sample-0")?.flag == original }
        #expect(source.asset(id: "sample-0")?.flag == original)
        #expect(manager.canRedo)
    }

    @Test func closingCommitsAChangeNoGestureCommitted() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil, autosaveDelay: .seconds(60))
        await model.open()

        model.recipe.global.exposure = 0.4
        model.close()
        await model.saveChanges()
        let saved = try #require(source.savedRecipes["stub"])
        #expect(try EditRecipe(jsonData: saved).global.exposure == 0.4)
    }

    /// Counts the masks asked for.
    private actor MaskCalls {
        var count = 0
        func next() -> Int {
            count += 1
            return count
        }
    }

    @Test func aMaskComputedBeforeTheImageWasTurnedIsThrownAwayAndComputedAgain() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        var saved = EditRecipe()
        saved.layers.append(AdjustmentLayer(mask: Mask(.sky)))
        let source = try StubSource(imageURL: url, recipeData: saved.jsonData())
        let model = EditorModel(assetID: "stub", source: source, renderer: nil)
        // The first mask comes late, after the turn; each mask tells which request made it by its width.
        let calls = MaskCalls()
        model.resolveMask = { _, _ in
            let call = await calls.next()
            if call == 1 {
                try? await Task.sleep(for: .milliseconds(300))
            }
            return CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: call, height: call))
        }
        await model.open()
        let id = try #require(model.recipe.layers.lazy.compactMap { $0.mask?.components.first { $0.kind.needsModel } }.first?.id)
        await eventually { model.pendingMaskCount == 1 }

        model.geometry.quarterTurns = 1
        await eventually { model.maskImages[id] != nil }
        #expect(model.maskImages[id]?.extent.width == 2, "computed in the new frame")
        // The late one, from the old frame, lands nowhere.
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.maskImages[id]?.extent.width == 2)
        #expect(model.pendingMaskCount == 0)
        #expect(await calls.count == 2)
    }

    @Test func decisionsGoThroughTheSource() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StubSource(imageURL: url)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil)
        await model.setRating(4)
        #expect(source.ratings == [4])
        await model.setKeywords(["a"])
        #expect(model.keywords == ["a"] && model.errorMessage == nil)
    }
}

@MainActor
struct PresetStoreTests {
    @Test func savesListsAppliesAndDeletesPresets() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PresetStoreTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PresetStore(directory: directory)
        #expect(store.presets.isEmpty)

        try store.save(AdjustmentSet(exposure: 0.7, saturation: -0.2), named: " Moody / Dusk ")
        try store.save(AdjustmentSet(contrast: 0.3), named: "Punch")
        #expect(store.presets.map(\.name) == ["Moody - Dusk", "Punch"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains("Moody - Dusk.json"))

        let reopened = PresetStore(directory: directory)
        #expect(reopened.presets.first?.adjustments.exposure == 0.7)

        let model = EditorModel(assetID: "stub", source: SampleLibrarySource(count: 1), renderer: nil)
        try model.apply(#require(store.presets.first))
        #expect(model.recipe.global.exposure == 0.7 && model.canUndo)

        try store.delete(store.presets[1])
        #expect(store.presets.count == 1)
        #expect(throws: PresetStore.PresetError.self) { try store.save(AdjustmentSet(), named: "   ") }
    }

    @Test func clipboardCopiesAdjustmentsBetweenEditors() {
        let clipboard = AdjustmentsClipboard()
        let source = SampleLibrarySource(count: 2)
        let first = EditorModel(assetID: "sample-0", source: source, renderer: nil)
        first.recipe.global.vibrance = 0.5
        first.geometry.angle = 5
        first.copyAdjustments(to: clipboard)

        let second = EditorModel(assetID: "sample-1", source: source, renderer: nil)
        second.geometry.crop = UnitRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        second.pasteAdjustments(from: clipboard)
        #expect(second.recipe.global.vibrance == 0.5)
        #expect(second.geometry.crop.width == 0.5 && second.geometry.angle == 0, "pasting keeps the photo's own crop")
    }

    @Test func presetsAndClipboardGoToTheLayerBeingEdited() {
        let clipboard = AdjustmentsClipboard()
        let model = EditorModel(assetID: "sample-0", source: SampleLibrarySource(count: 1), renderer: nil)
        model.recipe.global.vibrance = 0.5
        model.addMaskLayer(.linearGradient(LinearGradientMask()))
        #expect(!model.inspector.canSavePreset, "a new mask holds nothing to save")

        var preset = AdjustmentSet()
        preset.exposure = 1
        model.apply(Preset(name: "Bright", adjustments: preset))
        #expect(model.selectedLayer?.adjustments.exposure == 1 && model.recipe.global.exposure == nil)
        #expect(model.recipe.global.vibrance == 0.5, "the whole photo keeps its own")
        #expect(model.inspector.canSavePreset)

        model.copyAdjustments(to: clipboard)
        #expect(clipboard.adjustments?.exposure == 1 && clipboard.adjustments?.vibrance == nil)
        model.selectedLayerID = nil
        model.pasteAdjustments(from: clipboard)
        #expect(model.recipe.global.exposure == 1 && model.recipe.global.vibrance == nil)
    }
}

@MainActor
struct BatchEditingTests {
    @Test func turnsAndMirrorsPhotosFromTheGrid() async throws {
        let source = SampleLibrarySource(count: 2)
        let edited = source.assets[0], untouched = source.assets[1]
        let recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 0.8))
        try await source.saveEdit(EditingOutput(recipeData: recipe.jsonData(), renderedJPEG: Data()), for: edited)

        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        let count = try await BatchEditing.apply(.rotateRight, to: [edited, untouched], in: source, undoManager: manager)
        manager.endUndoGrouping()
        #expect(count == 2)
        func saved(_ asset: LibraryAsset) async throws -> EditRecipe? {
            try await source.editingInput(for: asset).recipeData.map { try EditRecipe(jsonData: $0) }
        }
        // The adjustments stay; the untouched photo gets a recipe of its own.
        #expect(try await saved(edited)?.geometry?.quarterTurns == 1)
        #expect(try await saved(edited)?.global.exposure == 0.8)
        #expect(try await saved(untouched)?.geometry?.quarterTurns == 1)
        #expect(manager.canUndo && manager.undoActionName == "Rotate Right")

        // Turned back, the untouched photo is untouched again.
        try await BatchEditing.apply(.rotateLeft, to: [edited, untouched], in: source)
        #expect(source.asset(id: untouched.id)?.hasEdit == false)
        #expect(try await saved(edited)?.geometry == nil)
        #expect(try await saved(edited)?.global.exposure == 0.8)
    }

    @Test func aPhotoThatCantBeReadIsSkippedAndEachPhotoIsReadOnce() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("batch-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        let source = StubSource(imageURL: url, count: 3)
        source.unreadableIDs = ["stub-1"]
        let clipboard = AdjustmentsClipboard()
        clipboard.copy(AdjustmentSet(exposure: 0.6))

        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        let count = try await BatchEditing.pasteAdjustments(to: Array(source.assets), in: source, from: clipboard, undoManager: manager)
        manager.endUndoGrouping()
        #expect(count == 2)
        #expect(source.inputRequests == ["stub", "stub-1", "stub-2"], "one read per photo")
        #expect(Set(source.savedRecipes.keys) == ["stub", "stub-2"])
        #expect(manager.undoActionName == "Paste Adjustments")

        // The undo goes back over the photos written only.
        manager.undo()
        await eventually { source.savedOutputs.count == 4 }
        #expect(source.savedOutputs.suffix(2).map(\.isReset) == [true, true])
        #expect(source.inputRequests.suffix(2) == ["stub", "stub-2"])
    }

    @Test func copiesAndPastesSavedAdjustmentsFromTheGrid() async throws {
        let source = SampleLibrarySource(count: 3)
        let clipboard = AdjustmentsClipboard()
        let edited = source.assets[0], target = source.assets[1]
        let recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 0.8))
        let output = try EditingOutput(recipeData: recipe.jsonData(), renderedJPEG: Data())
        try await source.saveEdit(output, for: edited)

        try await BatchEditing.copyAdjustments(of: edited, from: source, to: clipboard)
        #expect(clipboard.adjustments?.exposure == 0.8)
        await #expect(throws: BatchEditing.BatchError.self) {
            try await BatchEditing.copyAdjustments(of: source.assets[2], from: source, to: clipboard)
        }

        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        let count = try await BatchEditing.pasteAdjustments(to: [target], in: source, from: clipboard, undoManager: manager)
        manager.endUndoGrouping()
        #expect(count == 1)
        let saved = try await source.editingInput(for: target).recipeData
        #expect(try EditRecipe(jsonData: #require(saved)).global.exposure == 0.8)
        #expect(source.asset(id: target.id)?.hasEdit == true)
        #expect(manager.canUndo && manager.undoActionName == "Paste Adjustments")

        // Undo restores the photo to untouched; redo pastes again.
        manager.undo()
        for _ in 0 ..< 100 where source.asset(id: target.id)?.hasEdit == true {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(source.asset(id: target.id)?.hasEdit == false)
        for _ in 0 ..< 100 where !manager.canRedo {
            try await Task.sleep(for: .milliseconds(10))
        }
        manager.redo()
        for _ in 0 ..< 100 where source.asset(id: target.id)?.hasEdit != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(source.asset(id: target.id)?.hasEdit == true)
    }
}
