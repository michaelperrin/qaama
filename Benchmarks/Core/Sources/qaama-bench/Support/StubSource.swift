import CoreGraphics
import Foundation
import LibraryKit
import Observation

/// A library source of one photo on disk, for driving an `EditorModel` without a library: as the
/// stub of EditorKit's tests. Saves are kept in memory.
@Observable
final class StubSource: LibrarySource {
    let displayName = "Bench"
    var assets: AssetCollection
    let capabilities: Set<LibraryCapability> = [.rating, .flag, .keywords, .editing]
    let queryCapabilities: Set<QueryCapability> = []
    var query = LibraryQuery.default
    let imageURL: URL
    var recipeData: Data?
    private(set) var saves = 0

    init(imageURL: URL, recipeData: Data? = nil, pixelSize: (width: Int, height: Int)) {
        self.imageURL = imageURL
        self.recipeData = recipeData
        assets = AssetCollection([LibraryAsset(id: "bench", pixelWidth: pixelSize.width, pixelHeight: pixelSize.height, creationDate: nil, isFavorite: false)])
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

    func setRating(_: Int, for _: LibraryAsset) async throws {}
    func setFlag(_: ItemFlag, for _: LibraryAsset) async throws {}
    func setKeywords(_: [String], for _: LibraryAsset) async throws {}

    func editingInput(for _: LibraryAsset) async throws -> EditingInput {
        EditingInput(imageURL: imageURL, recipeData: recipeData)
    }

    func saveEdit(_ output: EditingOutput, for _: LibraryAsset) async throws {
        recipeData = output.recipeData
        saves += 1
    }
}
