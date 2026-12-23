import CoreGraphics
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import LibraryKit
import Testing
import UniformTypeIdentifiers

@MainActor
struct JPEGConversionModelTests {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("JPEGConversionModelTests-\(UUID().uuidString)")

    private func makeSource() throws -> ConversionSource {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let url = base.appendingPathComponent("DSCF1.png")
        let context = try #require(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return ConversionSource(imageURL: url)
    }

    private func photo(_ id: String, isRAW: Bool = true, hasEdit: Bool = false) -> LibraryAsset {
        LibraryAsset(id: id, pixelWidth: 32, pixelHeight: 16, creationDate: nil, isFavorite: false, hasEdit: hasEdit, isRAW: isRAW)
    }

    @Test func rendersWhatTheCameraJPEGDoesNotShow() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeSource()
        source.pairs = ["pair", "edited pair"]
        let model = JPEGConversionModel(assets: [photo("raw"), photo("pair"), photo("edited pair", hasEdit: true), photo("jpeg", isRAW: false)],
                                        source: source)
        #expect(model.assets.map(\.id) == ["raw", "pair", "edited pair"], "only the RAW photos of a selection")
        await model.run(undoManager: nil)
        #expect(source.received.map(\.id) == ["raw", "pair", "edited pair"])
        #expect(source.received.map(\.width) == [32, nil, 32], "the pair without an edit keeps its camera's JPEG")
        #expect(source.received.first?.name == "DSCF1.jpg")
        #expect(model.isFinished && model.failures.isEmpty && model.convertedIDs.count == 3)
    }

    @Test func aPhotoThatFailsIsListedAndTheOthersConverted() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeSource()
        source.unreadable = ["a"]
        source.refused = ["b"]
        let model = JPEGConversionModel(assets: [photo("a"), photo("b"), photo("c")], source: source)
        await model.run(undoManager: nil)
        #expect(source.received.map(\.id) == ["b", "c"] && model.convertedIDs == ["c"] && model.failures.count == 2)
    }

    @Test func stoppingChangesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeSource()
        let model = JPEGConversionModel(assets: [photo("a"), photo("b")], source: source)
        source.onRead = { model.cancel() }
        await model.run(undoManager: nil)
        #expect(source.received.isEmpty && model.convertedIDs.isEmpty && model.isFinished)
    }

    @Test func pairsKeepOneFileAndOtherRAWPhotosAreConverted() {
        let pairs: Set = ["pair", "edited"]
        func choice(_ assets: LibraryAsset...) -> RAWFileChoice? {
            RAWFileChoice(assets) { pairs.contains($0.id) }
        }
        #expect(choice(photo("jpeg", isRAW: false)) == nil)
        #expect(choice(photo("raw")) == .convert)
        #expect(choice(photo("pair"), photo("jpeg", isRAW: false)) == .keepOne(canKeepRAW: true))
        #expect(choice(photo("pair"), photo("raw")) == .convert)
        // Photos holds the pair as one photo, edited on its JPEG.
        #expect(choice(photo("edited", hasEdit: true)) == .keepOne(canKeepRAW: false))
        var separate = photo("edited", hasEdit: true)
        separate.pairedAssetID = "jpeg"
        #expect(choice(separate) == .keepOne(canKeepRAW: true))
        #expect(RAWFileCommand.allCases.filter(RAWFileChoice.convert.offers) == [.convertToJPEG])
        #expect(RAWFileCommand.allCases.filter(RAWFileChoice.keepOne(canKeepRAW: false).offers) == [.keepOnlyJPEG])
    }

    @Test func theQuestionSaysWhatBecomesOfTheFiles() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeSource()
        source.pairs = ["pair", "edited"]
        let pair = photo("pair"), edited = photo("edited", hasEdit: true)

        let kept = try #require(await RAWFileRequest.make(.keepOnlyJPEG, for: [pair], in: source))
        #expect(kept.title == "Keep only the JPEG of this photo?" && kept.message == "Trashed. The camera’s JPEG is kept as it is.")
        let replaced = try #require(await RAWFileRequest.make(.keepOnlyJPEG, for: [edited], in: source))
        #expect(replaced.message.contains("A new JPEG, edits included, replaces the camera’s."))
        let mixed = try #require(await RAWFileRequest.make(.convertToJPEG, for: [photo("raw"), pair, edited], in: source))
        #expect(mixed.title == "Convert 3 RAW photos to JPEG?" && mixed.message.contains("1 of them keeps the camera’s JPEG as it is."))

        let raw = try #require(await RAWFileRequest.make(.keepOnlyRAW, for: [photo("raw"), pair, edited], in: source))
        #expect(raw.assets.map(\.id) == ["pair"] && raw.message.contains("1 edited pair is left as it is"))
        #expect(await RAWFileRequest.make(.keepOnlyRAW, for: [photo("raw")], in: source) == nil)
    }
}

/// A library that notes what it is given to convert.
@MainActor
private final class ConversionSource: LibrarySource {
    let displayName = "Conversion"
    let assets = AssetCollection([LibraryAsset]())
    let capabilities: Set<LibraryCapability> = [.editing, .conversion]
    let queryCapabilities: Set<QueryCapability> = []
    var query = LibraryQuery.default
    let imageURL: URL
    var pairs: Set<String> = []
    var unreadable: Set<String> = []
    var refused: Set<String> = []
    var onRead: () -> Void = {}
    /// The photos in order, with the name and the width of the JPEG rendered, if any.
    var received: [(id: String, name: String?, width: Int?)] = []

    init(imageURL: URL) {
        self.imageURL = imageURL
    }

    func asset(id _: LibraryAsset.ID) -> LibraryAsset? {
        nil
    }

    func load() async {}
    func thumbnail(for _: LibraryAsset, pixelSize _: CGSize, fit _: ThumbnailFit) async -> CGImage? {
        nil
    }

    func fullSizeImage(for _: LibraryAsset) async -> CGImage? {
        nil
    }

    func setRating(_: Int, for _: LibraryAsset) async throws {}
    func saveEdit(_: EditingOutput, for _: LibraryAsset) async throws {}

    func conversionNotice(for _: [LibraryAsset]) -> String {
        "Trashed."
    }

    func keepRAWNotice(for _: [LibraryAsset]) -> String {
        "Trashed."
    }

    func resourceInfo(for asset: LibraryAsset) async -> AssetResourceInfo {
        AssetResourceInfo(isRAW: true, hasJPEGTwin: pairs.contains(asset.id), originalFileName: "DSCF1.RAF")
    }

    func editingInput(for asset: LibraryAsset) async throws -> EditingInput {
        onRead()
        guard !unreadable.contains(asset.id) else { throw LibrarySourceError.assetUnavailable }
        return EditingInput(imageURL: imageURL, recipeData: nil)
    }

    func hasCameraJPEG(for asset: LibraryAsset) async -> Bool {
        pairs.contains(asset.id)
    }

    func convertToJPEG(_ conversions: [JPEGConversion], named _: String, undoManager _: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        for conversion in conversions {
            let source = conversion.rendered.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
            let width = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil)?.width }
            received.append((conversion.asset.id, conversion.rendered?.lastPathComponent, width))
        }
        return Dictionary(uniqueKeysWithValues: refused.map { ($0, LibrarySourceError.assetUnavailable) })
    }
}
