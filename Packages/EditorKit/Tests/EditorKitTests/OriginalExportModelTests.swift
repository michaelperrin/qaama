import CoreGraphics
@testable import EditorKit
import Foundation
import LibraryKit
import Testing

@MainActor
struct OriginalExportModelTests {
    @Test func theFilesOfAPhotoTakeOneNumberWhenOneIsTaken() {
        var taken: Set = ["dscf0001.jpg", "dscf0001 2.raf"]
        #expect(OriginalExportModel.uniqueNames(for: ["DSCF0001.RAF", "DSCF0001.JPG"], taken: &taken) == ["DSCF0001 3.RAF", "DSCF0001 3.JPG"])
        #expect(OriginalExportModel.uniqueNames(for: ["IMG_0002.HEIC"], taken: &taken) == ["IMG_0002.HEIC"])
        #expect(OriginalExportModel.uniqueNames(for: ["IMG_0002.heic"], taken: &taken) == ["IMG_0002 2.heic"])
    }

    /// The original leaves as it is, edit or not, and a failure doesn't stop the others.
    @Test func writesTheOriginalsIntoTheFolderAndListsFailures() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("OriginalExportModelTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let original = base.appendingPathComponent("IMG_0004.png"), folder = base.appendingPathComponent("Out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: original)
        try Data([9]).write(to: folder.appendingPathComponent("IMG_0004.png"))

        let source = StubSource(imageURL: original, count: 2)
        let model = OriginalExportModel(assets: [source.assets[0], LibraryAsset(id: "gone", pixelWidth: 1, pixelHeight: 1, creationDate: nil, isFavorite: false)],
                                        source: OriginalFileSource(file: original, stub: source))
        await model.run(to: folder)
        #expect(model.writtenCount == 1 && model.completedCount == 2 && model.failures.count == 1)
        #expect(try Data(contentsOf: folder.appendingPathComponent("IMG_0004 2.png")) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: folder.appendingPathComponent("IMG_0004.png")) == Data([9]), "the file already there stays")
        #expect(FileManager.default.fileExists(atPath: original.path), "the original stays where it is")
    }
}

/// The stub library, with its one file behind its photos and none behind any other.
@MainActor
private final class OriginalFileSource: LibrarySource {
    let file: URL
    let stub: StubSource

    init(file: URL, stub: StubSource) {
        self.file = file
        self.stub = stub
    }

    var displayName: String {
        stub.displayName
    }

    var assets: AssetCollection {
        stub.assets
    }

    let lastLoadDuration: Duration? = nil
    let capabilities: Set<LibraryCapability> = [.editing]
    let queryCapabilities: Set<QueryCapability> = []
    var query = LibraryQuery.default

    func asset(id: LibraryAsset.ID) -> LibraryAsset? {
        stub.asset(id: id)
    }

    func load() async {}
    func thumbnail(for _: LibraryAsset, pixelSize _: CGSize, fit _: ThumbnailFit) async -> CGImage? {
        nil
    }

    func fullSizeImage(for _: LibraryAsset) async -> CGImage? {
        nil
    }

    func setRating(_: Int, for _: LibraryAsset) async throws {}
    func editingInput(for asset: LibraryAsset) async throws -> EditingInput {
        try await stub.editingInput(for: asset)
    }

    func saveEdit(_: EditingOutput, for _: LibraryAsset) async throws {}

    func fileURL(for asset: LibraryAsset) -> URL? {
        stub.asset(id: asset.id) == nil ? nil : file
    }
}
