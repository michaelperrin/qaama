import CoreGraphics
import Foundation
import ImageIO
@testable import LibraryKit
import Testing
import UniformTypeIdentifiers

/// Replacing the RAW photos of a folder by JPEGs, and undoing it. The trash is a folder next to the
/// photos, never the user's.
@MainActor
struct JPEGConversionTests {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("JPEGConversionTests-\(UUID().uuidString)")
    private var root: URL {
        base.appendingPathComponent("Photos")
    }

    private var trash: URL {
        base.appendingPathComponent("Trash")
    }

    /// A folder with a fake RAW (what matters is its type and name) and, if asked, its camera JPEG.
    private func makeSource(twin: Bool) async throws -> (source: FolderLibrarySource, raw: LibraryAsset) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([0x46, 0x55, 0x4A, 0x49]).write(to: root.appendingPathComponent("DSCF1.RAF"))
        if twin {
            try writeJPEG(to: root.appendingPathComponent("DSCF1.JPG"), width: 12)
        }
        let source = try FolderLibrarySource(folder: CatalogFolder(bookmark: Data(), displayName: "Source"), url: root, store: CatalogStore.inMemory(),
                                             previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")), trash: .folder(trash))
        await source.load()
        await wait { !source.isScanning && source.assets.count == 1 }
        return try (source, #require(source.assets.first { $0.isRAW }))
    }

    private func writeJPEG(to url: URL, width: Int) throws {
        let context = try #require(CGContext(data: nil, width: width, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func rendered() throws -> URL {
        let url = base.appendingPathComponent("DSCF1.jpg")
        try writeJPEG(to: url, width: 24)
        return url
    }

    /// Every file of the folder with its bytes: what an undo must give back.
    private func contents() throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { !$0.hasPrefix(".") }
        return try Dictionary(uniqueKeysWithValues: names.map { try ($0, Data(contentsOf: root.appendingPathComponent($0))) })
    }

    private func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func convert(_ raw: LibraryAsset, in source: FolderLibrarySource, rendered: URL?, _ manager: UndoManager) async throws -> [LibraryAsset.ID: any Error] {
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        defer { manager.endUndoGrouping() }
        return try await source.convertToJPEG([JPEGConversion(asset: raw, rendered: rendered)], named: "Convert to JPEG", undoManager: manager)
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: base)
    }

    @Test func aRenderedJPEGTakesThePlaceOfTheRAWWithItsDecisions() async throws {
        defer { cleanUp() }
        let (source, raw) = try await makeSource(twin: false)
        #expect(await !source.hasCameraJPEG(for: raw))
        try await source.setRating(4, for: raw)
        try await source.setKeywords(["lapland"], for: raw)
        try await source.setCaptureDate(Date(timeIntervalSince1970: 1_700_000_000), for: raw)
        try await source.saveEdit(EditingOutput(recipeData: Data(#"{"version":1}"#.utf8), renderedJPEG: Data()), for: raw)
        let before = try contents()
        let manager = UndoManager()

        #expect(try await convert(raw, in: source, rendered: rendered(), manager).isEmpty)
        await wait { !source.isScanning && source.assets.count == 1 && source.assets[0].id != raw.id }
        #expect(try contents().keys.sorted() == ["DSCF1.jpg", "DSCF1.jpg.qaama"])
        let jpeg = try #require(source.assets.first)
        #expect(!jpeg.isRAW && !jpeg.hasEdit && jpeg.rating == 4 && jpeg.keywords == ["lapland"])
        #expect(source.captureDate(for: jpeg) == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(manager.undoActionName == "Convert to JPEG")
        let after = try contents()

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(try contents() == before)
        await wait { !source.isScanning && source.assets.first?.isRAW == true }
        #expect(source.assets.count == 1 && source.assets.first?.hasEdit == true && source.assets.first?.rating == 4)

        manager.redo()
        await source.waitUntilFilesAreIdle()
        #expect(try contents() == after)
    }

    @Test func theCameraJPEGStaysAsItIsAndTakesTheDecisions() async throws {
        defer { cleanUp() }
        let (source, raw) = try await makeSource(twin: true)
        #expect(await source.hasCameraJPEG(for: raw))
        try await source.setRating(5, for: raw)
        var own = Sidecar(keywords: ["own"])
        own.rating = 1
        try own.write(forImageAt: root.appendingPathComponent("DSCF1.JPG"))
        let before = try contents()
        let manager = UndoManager()

        #expect(try await convert(raw, in: source, rendered: nil, manager).isEmpty)
        #expect(try contents().keys.sorted() == ["DSCF1.JPG", "DSCF1.JPG.qaama"])
        #expect(try contents()["DSCF1.JPG"] == before["DSCF1.JPG"], "not encoded again")
        await wait { !source.isScanning && source.assets.first?.isRAW == false && source.assets.first?.rating == 5 }
        #expect(source.assets.count == 1 && source.assets.first?.rating == 5 && source.assets.first?.keywords == ["own"])

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(try contents() == before)
    }

    @Test func aRenderedJPEGReplacesTheCameraJPEGToo() async throws {
        defer { cleanUp() }
        let (source, raw) = try await makeSource(twin: true)
        let before = try contents()
        let manager = UndoManager()

        let file = try rendered()
        #expect(try await convert(raw, in: source, rendered: file, manager).isEmpty)
        #expect(try contents() == ["DSCF1.jpg": Data(contentsOf: file)])
        await wait { !source.isScanning && source.assets.count == 1 && source.assets.first?.isRAW == false }
        #expect(source.assets.first?.isRAW == false && source.assets.first?.pairedAssetID == nil)

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(try contents() == before)
    }

    @Test func aFailureLeavesEveryFileInPlace() async throws {
        defer { cleanUp() }
        let (source, raw) = try await makeSource(twin: true)
        try await source.setRating(3, for: raw)
        let before = try contents()
        let manager = UndoManager()
        let failures = try await convert(raw, in: source, rendered: base.appendingPathComponent("missing.jpg"), manager)
        #expect(failures[raw.id] != nil)
        #expect(try contents() == before)
    }

    @Test func undoingOnceTheTrashIsEmptiedKeepsTheJPEG() async throws {
        defer { cleanUp() }
        let (source, raw) = try await makeSource(twin: false)
        let manager = UndoManager()
        _ = try await convert(raw, in: source, rendered: rendered(), manager)
        try FileManager.default.removeItem(at: trash)
        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(try contents().keys.sorted() == ["DSCF1.jpg"])
    }

    @Test func aNameTakenByAnotherPhotoGetsANumber() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = root.appendingPathComponent("DSCF1.RAF"), other = root.appendingPathComponent("DSCF1.jpg")
        try Data([1]).write(to: raw)
        try Data([2]).write(to: other)
        let done = try PhotoFiles.convert(RAWFileConversion(assetID: "a", raw: raw, rendered: rendered()), into: .folder(trash))
        #expect(done.removing.map(\.lastPathComponent) == ["DSCF1 2.jpg"])
        #expect(try Data(contentsOf: other) == Data([2]))
    }

    // MARK: - The Photos library

    @Test func inRecentlyDeletedTheRAWAndItsJPEGSwapPlaces() {
        let trash = PhotosTrash()
        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        trash.replace([(originals: ["raw", "twin"], copy: "jpeg"), (originals: ["raw2"], copy: "jpeg2")], named: "Convert to JPEG", undoManager: manager)
        manager.endUndoGrouping()
        #expect(trash.ids == ["raw", "twin", "raw2"] && manager.undoActionName == "Convert to JPEG")
        manager.undo()
        #expect(trash.ids == ["jpeg", "jpeg2"])
        manager.redo()
        #expect(trash.ids == ["raw", "twin", "raw2"])

        // A RAW deleted for good can't come back: its JPEG stays in the library.
        trash.forget(["raw2"])
        manager.undo()
        #expect(trash.ids == ["jpeg"])
    }

    @Test func theJPEGOfADeletedRAWIsNotHiddenAsItsTwin() {
        let index = PhotosIndexSnapshot(rawIDs: ["raw", "other"], pairs: [PhotosAssetPair(rawID: "raw", twinID: "jpeg"), PhotosAssetPair(rawID: "other", twinID: "twin")])
        #expect(index.parted(by: []) == index)
        #expect(index.parted(by: ["raw"]).twinIDs == ["twin"])
        // Nor is a RAW a pair once its JPEG alone was deleted.
        #expect(index.parted(by: ["jpeg"]).pairedIDs["raw"] == nil)
        #expect(index.parted(by: ["raw", "jpeg"]).twinIDs == ["jpeg", "twin"], "deleted together, still a pair")
    }

    @Test func keepingOnlyTheRAWTrashesTheJPEGAndUndoingBringsItBack() async throws {
        defer { cleanUp() }
        let (source, raw) = try await makeSource(twin: true)
        #expect(source.isRAWPair(raw))
        try await source.setRating(4, for: raw)
        let before = try contents()
        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        #expect(try await source.keepOnlyRAW([raw], undoManager: manager).isEmpty)
        manager.endUndoGrouping()
        #expect(try contents().keys.sorted() == ["DSCF1.RAF", "DSCF1.RAF.qaama"])
        #expect(manager.undoActionName == "Keep Only RAW")
        await wait { !source.isScanning && source.asset(id: raw.id)?.pairedAssetID == nil }
        let kept = try #require(source.asset(id: raw.id))
        #expect(!source.isRAWPair(kept) && kept.rating == 4)
        // Nothing left to delete: the RAW isn't touched.
        #expect(try await source.keepOnlyRAW([kept], undoManager: nil).count == 1)

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(try contents() == before)
        await wait { source.asset(id: raw.id)?.pairedAssetID != nil }
        #expect(source.asset(id: raw.id)?.pairedAssetID == raw.pairedAssetID)
    }

    @Test func theTwinOfAKeptRAWGoesAloneToRecentlyDeleted() {
        let trash = PhotosTrash()
        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        trash.replace([(originals: ["twin"], copy: nil), (originals: ["pair"], copy: "raw")], named: "Keep Only RAW", undoManager: manager)
        manager.endUndoGrouping()
        #expect(trash.ids == ["twin", "pair"])
        manager.undo()
        #expect(trash.ids == ["raw"])
        manager.redo()
        #expect(trash.ids == ["twin", "pair"])
    }
}
