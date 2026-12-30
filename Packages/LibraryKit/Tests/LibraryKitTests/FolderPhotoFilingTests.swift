import CoreGraphics
import Foundation
import ImageIO
@testable import LibraryKit
import Testing
import UniformTypeIdentifiers

/// Deleting and duplicating the photos of a folder, and undoing both. The trash is a folder next to
/// the photos, never the user's.
@MainActor
struct FolderPhotoFilingTests {
    @MainActor
    private struct Fixture {
        let base: URL
        let root: URL
        let trash: URL
        let source: FolderLibrarySource
        let store: CatalogStore

        func names(in directory: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        }

        func asset(named name: String) async -> LibraryAsset? {
            for asset in source.assets where await source.resourceInfo(for: asset).originalFileName == name {
                return asset
            }
            return nil
        }
    }

    /// A folder of small images, loaded. `rawTwinOf` names an image that gets a fake RAW next to it:
    /// the pairing looks at types and names, not pixels.
    private func makeFixture(images: [String] = ["a.png", "b.png", "c.png"], rawTwinOf paired: String? = nil) async throws -> Fixture {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolderPhotoFilingTests-\(UUID().uuidString)")
        let root = base.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in images {
            let context = CGContext(data: nil, width: 12, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 6))
            let type = name.hasSuffix(".jpg") ? UTType.jpeg : UTType.png
            let destination = CGImageDestinationCreateWithURL(root.appendingPathComponent(name) as CFURL, type.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
        if let paired {
            let raw = root.appendingPathComponent(paired).deletingPathExtension().appendingPathExtension("RAF")
            try Data([0x46, 0x55, 0x4A, 0x49]).write(to: raw)
        }
        let store = try CatalogStore.inMemory()
        let trash = base.appendingPathComponent("Trash")
        let source = FolderLibrarySource(folder: CatalogFolder(bookmark: Data(), displayName: "Source"), url: root, store: store,
                                         previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")), trash: .folder(trash))
        await source.load()
        let fixture = Fixture(base: base, root: root, trash: trash, source: source, store: store)
        await wait { !source.isScanning && source.assets.count == images.count }
        return fixture
    }

    /// Waits for the catalog and the scans to catch up, up to two seconds.
    private func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// An undo manager that groups by hand: tests have no run loop to close an event's group.
    private func makeUndoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    @discardableResult
    private func step<T>(_ manager: UndoManager, _ change: () async throws -> T) async rethrows -> T {
        manager.beginUndoGrouping()
        defer { manager.endUndoGrouping() }
        return try await change()
    }

    @Test func deletingMovesTheFileAndItsSidecarToTheTrashAndUndoingBringsThePhotoBackAsItWas() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        let photo = try #require(await fixture.asset(named: "b.png"))
        try await source.setRating(4, for: photo)
        #expect(source.deletionNotice(for: [photo]) == "Its file will be moved to the Trash.")

        let deleted = try await step(manager) { try await source.delete([photo], undoManager: manager) }
        #expect(deleted)
        await wait { source.assets.count == 2 }
        #expect(source.asset(id: photo.id) == nil && source.index(of: photo.id) == nil)
        #expect(fixture.names(in: fixture.root) == ["a.png", "c.png"])
        #expect(fixture.names(in: fixture.trash) == ["b.png", "b.png.qaama"])
        #expect(manager.undoActionName == "Delete Photo")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        await wait { source.asset(id: photo.id) != nil }
        #expect(fixture.names(in: fixture.root) == ["a.png", "b.png", "b.png.qaama", "c.png"])
        #expect(source.asset(id: photo.id)?.rating == 4, "the same photo, under the same identifier, with its decisions")
        #expect(source.assets.count == 3)

        // And the deletion can be made again, then undone again.
        #expect(manager.redoActionName == "Delete Photo")
        manager.redo()
        await source.waitUntilFilesAreIdle()
        await wait { source.assets.count == 2 }
        #expect(fixture.names(in: fixture.root) == ["a.png", "c.png"])
        manager.undo()
        await source.waitUntilFilesAreIdle()
        await wait { source.assets.count == 3 }
        #expect(source.asset(id: photo.id)?.rating == 4)
    }

    @Test func severalPhotosAreDeletedAsOneStep() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        let photos = Array(source.assets.prefix(2))
        #expect(source.deletionNotice(for: photos) == "Their files will be moved to the Trash.")

        try await step(manager) { try await source.delete(photos, undoManager: manager) }
        await wait { source.assets.count == 1 }
        #expect(fixture.names(in: fixture.root).count == 1)
        #expect(manager.undoActionName == "Delete Photos")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        await wait { source.assets.count == 3 }
        #expect(Set(source.assets.map(\.id)).isSuperset(of: photos.map(\.id)))
    }

    @Test func deletingAPhotoThatIsGoneFails() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let stranger = LibraryAsset(id: UUID().uuidString, pixelWidth: 1, pixelHeight: 1, creationDate: nil, isFavorite: false)
        await #expect(throws: LibrarySourceError.self) { try await fixture.source.delete([stranger], undoManager: nil) }

        // The file was removed behind the catalog's back: nothing to move, and the failure is told.
        let photo = try #require(await fixture.asset(named: "a.png"))
        try FileManager.default.removeItem(at: #require(fixture.source.fileURL(for: photo)))
        await #expect(throws: LibrarySourceError.self) { try await fixture.source.delete([photo], undoManager: nil) }
    }

    @Test func aRAWShownForItsPairTakesItsHiddenJPEGAlong() async throws {
        let fixture = try await makeFixture(images: ["DSCF0001.jpg", "other.png"], rawTwinOf: "DSCF0001.jpg")
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        // Two photos listed for three files: the pair shows as its RAW.
        let raw = try #require(source.assets.first { $0.isRAW })
        #expect(raw.pairedAssetID != nil && source.assets.count == 2)

        try await source.duplicate([raw], undoManager: nil)
        await wait { source.assets.count == 3 && !source.isScanning }
        #expect(fixture.names(in: fixture.root) == ["DSCF0001 copy.RAF", "DSCF0001 copy.jpg", "DSCF0001.RAF", "DSCF0001.jpg", "other.png"])
        #expect(source.assets.count(where: { $0.isRAW && $0.pairedAssetID != nil }) == 2, "the copies are a pair too")

        try await step(manager) { try await source.delete([raw], undoManager: manager) }
        await wait { source.asset(id: raw.id) == nil && !source.isScanning }
        #expect(fixture.names(in: fixture.root) == ["DSCF0001 copy.RAF", "DSCF0001 copy.jpg", "other.png"])
        #expect(source.assets.count == 2, "the JPEG didn't stay behind as a photo of its own")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        await wait { source.asset(id: raw.id)?.pairedAssetID != nil }
        #expect(source.asset(id: raw.id)?.pairedAssetID == raw.pairedAssetID)
    }

    /// Export Unmodified Original: the RAW and its hidden JPEG, as they are on disk; the drag, one file.
    @Test func theOriginalFilesOfAPairAreBothItsFiles() async throws {
        let fixture = try await makeFixture(images: ["DSCF0001.jpg", "other.png"], rawTwinOf: "DSCF0001.jpg")
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let raw = try #require(fixture.source.assets.first { $0.isRAW })
        let out = fixture.base.appendingPathComponent("Out"), single = fixture.base.appendingPathComponent("Single")
        for directory in [out, single] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let files = try await fixture.source.writeOriginalFiles(of: raw, into: out)
        #expect(files.map(\.lastPathComponent).sorted() == ["DSCF0001.RAF", "DSCF0001.jpg"])
        #expect(try Data(contentsOf: out.appendingPathComponent("DSCF0001.RAF")) == Data(contentsOf: fixture.root.appendingPathComponent("DSCF0001.RAF")))
        #expect(try await fixture.source.writeOriginal(of: raw, into: single).lastPathComponent == "DSCF0001.RAF")
        #expect(fixture.source.originalFileName(for: raw) == "DSCF0001.RAF")
    }

    @Test func whenTheTwinsAreShownEachPhotoIsDeletedOnItsOwn() async throws {
        let fixture = try await makeFixture(images: ["DSCF0001.jpg"], rawTwinOf: "DSCF0001.jpg")
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        source.query.includesPairedJPEGs = true
        await wait { source.assets.count == 2 }
        let raw = try #require(source.assets.first { $0.isRAW })

        try await source.delete([raw], undoManager: nil)
        await wait { source.assets.count == 1 && !source.isScanning }
        #expect(fixture.names(in: fixture.root) == ["DSCF0001.jpg"])
    }

    @Test func aCopyIsANewPhotoWithTheSameDecisionsAndUndoingTrashesIt() async throws {
        let fixture = try await makeFixture(images: ["a.png", "b.png"])
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        let photo = try #require(await fixture.asset(named: "a.png"))
        try await source.setRating(5, for: photo)
        try await source.setKeywords(["lapland"], for: photo)

        try await step(manager) { try await source.duplicate([photo], undoManager: manager) }
        await wait { source.assets.count == 3 && !source.isScanning }
        #expect(fixture.names(in: fixture.root) == ["a copy.png", "a copy.png.qaama", "a.png", "a.png.qaama", "b.png"])
        let copy = try #require(await fixture.asset(named: "a copy.png"))
        #expect(copy.id != photo.id)
        #expect(copy.rating == 5 && copy.keywords == ["lapland"])
        #expect(source.asset(id: photo.id)?.rating == 5, "the original is still itself")
        #expect(manager.undoActionName == "Duplicate")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        await wait { source.assets.count == 2 }
        #expect(fixture.names(in: fixture.root) == ["a.png", "a.png.qaama", "b.png"])
        #expect(fixture.names(in: fixture.trash) == ["a copy.png", "a copy.png.qaama"])

        // Redoing takes the very copy back out of the trash: the same photo again.
        manager.redo()
        await source.waitUntilFilesAreIdle()
        await wait { source.asset(id: copy.id) != nil }
        #expect(source.asset(id: copy.id)?.rating == 5)
    }

    @Test func aSourceThatDoesNotScanStillSeesItsDeletionAtOnce() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        // The second view of the folder that the map of every library uses: it only follows the catalog.
        let view = FolderLibrarySource(folder: CatalogFolder(id: fixture.source.id, bookmark: Data(), displayName: "Source"), url: fixture.root,
                                       store: fixture.store, scans: false, trash: .folder(fixture.trash))
        await view.load()
        await wait { view.assets.count == 3 }
        let photo = try #require(view.assets.first)

        try await view.delete([photo], undoManager: nil)
        await wait { view.assets.count == 2 }
        #expect(view.asset(id: photo.id) == nil)
        await wait { fixture.source.assets.count == 2 }
        #expect(fixture.source.asset(id: photo.id) == nil)
    }

    // MARK: - Moving

    @Test func aNewFolderWithSelectionTakesThePhotosWithTheirSidecarsAndUndoingRemovesIt() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        let a = try #require(await fixture.asset(named: "a.png")), b = try #require(await fixture.asset(named: "b.png"))
        try await source.setRating(4, for: a)

        try await step(manager) { try await source.moveToNewFolder([a.id, b.id], named: " Trip ", in: "", undoManager: manager) }
        await source.waitUntilFilesAreIdle()
        let trip = fixture.root.appendingPathComponent("Trip")
        #expect(fixture.names(in: fixture.root) == ["Trip", "c.png"])
        #expect(fixture.names(in: trip) == ["a.png", "a.png.qaama", "b.png"])
        #expect(manager.undoActionName == "New Folder with Selection")
        // The same photos, listed at once where they now are, with their decisions.
        await wait { source.fileURL(for: a)?.deletingLastPathComponent().lastPathComponent == "Trip" }
        #expect(source.fileURL(for: a)?.lastPathComponent == "a.png")
        #expect(source.asset(id: a.id)?.rating == 4 && source.assets.count == 3)
        await wait { source.subfolders.map(\.path) == ["Trip"] && !source.isScanning }
        #expect(source.subfolders.map(\.path) == ["Trip"])
        #expect(source.asset(id: a.id)?.rating == 4, "a scan finds the same photo where the catalog says")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: fixture.root) == ["a.png", "a.png.qaama", "b.png", "c.png"], "the folder made is gone")
        await wait { source.subfolders.isEmpty && !source.isScanning }
        #expect(source.asset(id: b.id) != nil && source.fileURL(for: b)?.deletingLastPathComponent().lastPathComponent == "Photos")

        manager.redo()
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: trip) == ["a.png", "a.png.qaama", "b.png"])
    }

    @Test func aNewFolderNeedsAFreeAndProperName() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let ids = try [#require(source.assets.first).id]
        for name in ["", "  ", ".hidden", "a/b", "a:b"] {
            await #expect(throws: LibrarySourceError.self) { try await source.moveToNewFolder(ids, named: name, in: "", undoManager: nil) }
        }
        try FileManager.default.createDirectory(at: fixture.root.appendingPathComponent("Taken"), withIntermediateDirectories: true)
        await #expect(throws: LibrarySourceError.self) { try await source.moveToNewFolder(ids, named: "Taken", in: "", undoManager: nil) }
        await #expect(throws: LibrarySourceError.self) { try await source.move(ids, toFolder: "../Elsewhere", undoManager: nil) }
        #expect(fixture.names(in: fixture.root) == ["Taken", "a.png", "b.png", "c.png"])
    }

    @Test func renamingASubfolderKeepsItsPhotosAndUndoingGivesItsNameBack() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        let a = try #require(await fixture.asset(named: "a.png"))
        try await source.setRating(3, for: a)
        try await source.moveToNewFolder([a.id], named: "Trip", in: "", undoManager: nil)
        await source.waitUntilFilesAreIdle()
        await wait { source.subfolders.map(\.path) == ["Trip"] && !source.isScanning }

        let renamed = try await step(manager) { try await source.renameFolder(at: "Trip", to: " Iceland ", undoManager: manager) }
        await source.waitUntilFilesAreIdle()
        #expect(renamed == "Iceland")
        #expect(manager.undoActionName == "Rename Folder")
        #expect(fixture.names(in: fixture.root.appendingPathComponent("Iceland")) == ["a.png", "a.png.qaama"])
        #expect(source.lastFolderRename?.from == "Trip" && source.lastFolderRename?.to == "Iceland")
        await wait { source.fileURL(for: a)?.deletingLastPathComponent().lastPathComponent == "Iceland" }
        #expect(source.asset(id: a.id)?.rating == 3, "the same photo, with its decisions")
        await wait { source.subfolders.map(\.path) == ["Iceland"] && !source.isScanning }
        #expect(source.subfolders.map(\.path) == ["Iceland"])

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: fixture.root) == ["Trip", "b.png", "c.png"])
        #expect(source.lastFolderRename?.to == "Trip")
        await wait { source.subfolders.map(\.path) == ["Trip"] && !source.isScanning }
        #expect(source.asset(id: a.id)?.rating == 3)

        // A change of case alone, which a case-insensitive volume sees as the same name.
        try await source.renameFolder(at: "Trip", to: "TRIP", undoManager: nil)
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: fixture.root) == ["TRIP", "b.png", "c.png"])
    }

    @Test func aSubfolderIsRenamedOnlyToAFreeAndProperName() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        for name in ["Trip", "Taken"] {
            try FileManager.default.createDirectory(at: fixture.root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for name in ["", ".hidden", "a/b", "a:b", "Taken"] {
            await #expect(throws: LibrarySourceError.self) { try await source.renameFolder(at: "Trip", to: name, undoManager: nil) }
        }
        await #expect(throws: LibrarySourceError.self) { try await source.renameFolder(at: "", to: "Elsewhere", undoManager: nil) }
        #expect(fixture.names(in: fixture.root) == ["Taken", "Trip", "a.png", "b.png", "c.png"])
    }

    @Test func aSubfolderIsFoundOnDiskInsideTheFolderOnly() async throws {
        let fixture = try await makeFixture(images: ["a.png"])
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        #expect(try fixture.source.directory(at: "").path == fixture.root.path)
        #expect(try fixture.source.directory(at: "2026/Lapland").path == fixture.root.path + "/2026/Lapland")
        #expect(throws: LibrarySourceError.self) { try fixture.source.directory(at: "../Elsewhere") }
    }

    @Test func aPairMovesTogetherWhicheverHalfIsChosen() async throws {
        let fixture = try await makeFixture(images: ["DSCF0001.jpg", "other.png"], rawTwinOf: "DSCF0001.jpg")
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        let raw = try #require(source.assets.first { $0.isRAW })
        let jpeg = try #require(raw.pairedAssetID)
        let other = try #require(await fixture.asset(named: "other.png"))
        try await source.moveToNewFolder([other.id], named: "Picked", in: "", undoManager: nil)
        await source.waitUntilFilesAreIdle()

        // The JPEG alone, as a grid showing the twins would give it: the RAW comes along.
        let moved = try await step(manager) { try await source.move([jpeg], toFolder: "Picked", undoManager: manager) }
        await source.waitUntilFilesAreIdle()
        #expect(moved == 1)
        #expect(fixture.names(in: fixture.root) == ["Picked"])
        #expect(fixture.names(in: fixture.root.appendingPathComponent("Picked")) == ["DSCF0001.RAF", "DSCF0001.jpg", "other.png"])
        #expect(manager.undoActionName == "Move Photo")
        await wait { !source.isScanning && source.asset(id: raw.id)?.pairedAssetID == jpeg }
        #expect(source.asset(id: raw.id)?.pairedAssetID == jpeg, "still a pair, under the same identifiers")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: fixture.root) == ["DSCF0001.RAF", "DSCF0001.jpg", "Picked"], "the folder made by another step stays")
    }

    @Test func aPhotoWhoseNameIsTakenStaysAndPhotosAlreadyThereAreLeftAlone() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let a = try #require(await fixture.asset(named: "a.png")), b = try #require(await fixture.asset(named: "b.png"))
        let picked = fixture.root.appendingPathComponent("Picked")
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        try Data([1]).write(to: picked.appendingPathComponent("a.png.qaama"))

        // a's sidecar name is taken there: a stays, whole; b moves.
        try await source.setRating(2, for: a)
        #expect(try await source.move([a.id, b.id], toFolder: "Picked", undoManager: nil) == 1)
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: fixture.root) == ["Picked", "a.png", "a.png.qaama", "c.png"])
        #expect(fixture.names(in: picked) == ["a.png.qaama", "b.png"])

        // Nothing left that can move: the failure is told.
        await #expect(throws: LibrarySourceError.self) { try await source.move([a.id], toFolder: "Picked", undoManager: nil) }
        // Already where they are asked to go, or not of this library: nothing happens.
        #expect(try await source.move([b.id], toFolder: "Picked", undoManager: nil) == 0)
        #expect(try await source.move([UUID().uuidString], toFolder: "", undoManager: nil) == 0)
    }

    // MARK: - Adding files from elsewhere

    @Test func filesDroppedFromElsewhereAreCopiedInAndUndoingTrashesTheCopies() async throws {
        let fixture = try await makeFixture(images: ["a.png"])
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        // Elsewhere on the disk: a photo of the same name and size as one there, one of the same name
        // but another size, a new one, and a file that isn't an image.
        let elsewhere = fixture.base.appendingPathComponent("Elsewhere")
        let other = fixture.base.appendingPathComponent("Other")
        for directory in [elsewhere, other] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(at: fixture.root.appendingPathComponent("a.png"), to: elsewhere.appendingPathComponent("a.png"))
        try FileManager.default.copyItem(at: fixture.root.appendingPathComponent("a.png"), to: elsewhere.appendingPathComponent("b.png"))
        let bigger = try Data(contentsOf: fixture.root.appendingPathComponent("a.png")) + Data(repeating: 0, count: 10)
        try bigger.write(to: other.appendingPathComponent("a.png"))
        try Data("notes".utf8).write(to: elsewhere.appendingPathComponent("notes.txt"))
        let files = ["a.png", "b.png", "notes.txt"].map { elsewhere.appendingPathComponent($0) } + [other.appendingPathComponent("a.png")]

        let added = try await step(manager) { try await source.add(files, toFolder: "", undoManager: manager) }
        #expect(added == 2)
        #expect(fixture.names(in: fixture.root) == ["a 2.png", "a.png", "b.png"])
        #expect(fixture.names(in: elsewhere) == ["a.png", "b.png", "notes.txt"], "the files dropped stay where they were")
        #expect(manager.undoActionName == "Add Photos")
        await wait { source.assets.count == 3 && !source.isScanning }
        #expect(source.assets.count == 3)

        manager.undo()
        await source.waitUntilFilesAreIdle()
        await wait { source.assets.count == 1 }
        #expect(fixture.names(in: fixture.root) == ["a.png"])
        #expect(fixture.names(in: fixture.trash) == ["a 2.png", "b.png"])

        // Nothing but what isn't an image: nothing added, nothing to undo.
        #expect(try await source.add([elsewhere.appendingPathComponent("notes.txt")], toFolder: "", undoManager: nil) == 0)
    }

    // MARK: - Copying from another library

    @Test func aPhotoOfAnotherLibraryIsCopiedWithItsDecisionsAndEditAndUndoingTrashesIt() async throws {
        // The other library: a folder of its own, with a pair and a photo rated, given keywords and edited.
        let other = try await makeFixture(images: ["DSCF0001.jpg", "b.png"], rawTwinOf: "DSCF0001.jpg")
        defer { try? FileManager.default.removeItem(at: other.base) }
        let raw = try #require(other.source.assets.first { $0.isRAW })
        let b = try #require(await other.asset(named: "b.png"))
        try await other.source.setRating(4, for: b)
        try await other.source.setKeywords(["lapland"], for: b)
        let recipe = Data("{\"recipe\":1}".utf8)
        try await other.source.saveEdit(EditingOutput(recipeData: recipe, renderedJPEG: Data(), isReset: false), for: b)
        await wait { other.source.asset(id: b.id)?.hasEdit == true }
        let edited = try #require(other.source.asset(id: b.id))

        // This folder already holds a "b.png", another photo.
        let fixture = try await makeFixture(images: ["b.png"])
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let manager = makeUndoManager()
        try FileManager.default.removeItem(at: fixture.root.appendingPathComponent("b.png"))
        try Data([1, 2, 3]).write(to: fixture.root.appendingPathComponent("b.png"))

        let copied = try await step(manager) { try await source.copy([raw, edited], from: other.source, toFolder: "", undoManager: manager) }
        #expect(copied == 2)
        #expect(fixture.names(in: fixture.root) == ["DSCF0001.RAF", "DSCF0001.jpg", "b 2.png", "b 2.png.qaama", "b.png"])
        let sidecar = try #require(try Sidecar.read(forImageAt: fixture.root.appendingPathComponent("b 2.png")))
        #expect(sidecar.rating == 4 && sidecar.keywords == ["lapland"] && sidecar.recipeData == recipe)
        #expect(sidecar.id.uuidString != edited.id, "a photo of its own")
        #expect(sidecar.captureDate == nil && sidecar.location == nil, "the copy's file says the same")
        #expect(manager.undoActionName == "Copy Photos")
        #expect(other.names(in: other.root).contains("b.png"), "the original stays")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: fixture.root) == ["b.png"])
    }

    /// Snapshots are the sidecar's: they outlive the edit, and follow the photo and its copies.
    @Test func snapshotsStayWithThePhotoAndACopyCanTakeAnotherEdit() async throws {
        let fixture = try await makeFixture(images: ["a.png"])
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let source = fixture.source
        let photo = try #require(source.assets.first)
        let url = fixture.root.appendingPathComponent("a.png")
        let recipe = Data(#"{"exposure":1}"#.utf8), other = Data(#"{"exposure":2}"#.utf8), snapshots = Data(#"{"entries":[]}"#.utf8)
        try await source.saveEdit(EditingOutput(recipeData: recipe, renderedJPEG: Data()), for: photo)
        try await source.saveSnapshotData(snapshots, for: photo)
        try await source.saveEdit(EditingOutput(recipeData: recipe, renderedJPEG: Data(), isReset: true), for: photo)
        #expect(try await source.snapshotData(for: photo) == snapshots, "reverting the photo leaves them")
        #expect(source.asset(id: photo.id)?.hasEdit == false)

        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        try await source.duplicate(photo, with: EditingOutput(recipeData: other, renderedJPEG: Data()), undoManager: manager)
        manager.endUndoGrouping()
        let copy = try #require(try Sidecar.read(forImageAt: fixture.root.appendingPathComponent("a copy.png")))
        #expect(copy.recipeData == other && copy.snapshotData == snapshots && copy.id.uuidString != photo.id)
        #expect(try Sidecar.read(forImageAt: url)?.recipeData == nil, "the photo is left as it is")

        manager.undo()
        await source.waitUntilFilesAreIdle()
        #expect(fixture.names(in: fixture.root) == ["a.png", "a.png.qaama"])
        manager.redo()
        await source.waitUntilFilesAreIdle()
        #expect(try Sidecar.read(forImageAt: fixture.root.appendingPathComponent("a copy.png"))?.recipeData == other)

        // Without its snapshots there is nothing left to keep.
        try await source.saveSnapshotData(nil, for: photo)
        #expect(try Sidecar.read(forImageAt: url) == nil)
    }

    @Test func thePhotosLibraryKeepsSnapshotsInFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PhotosSnapshots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PhotosSnapshots(directory: directory)
        let data = Data("{}".utf8)
        #expect(try await store.data(for: "A/L0/001") == nil)
        try await store.write(data, for: "A/L0/001")
        await store.copy(from: "A/L0/001", to: "B/L0/001")
        await store.copy(from: "C/L0/001", to: "D/L0/001")
        try await store.write(nil, for: "A/L0/001")
        #expect(try await store.data(for: "A/L0/001") == nil)
        #expect(try await store.data(for: "B/L0/001") == data)
        #expect(try await store.data(for: "D/L0/001") == nil)
    }
}
