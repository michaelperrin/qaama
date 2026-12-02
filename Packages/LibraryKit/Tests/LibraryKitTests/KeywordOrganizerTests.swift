import CoreGraphics
import Foundation
import ImageIO
@testable import LibraryKit
import Testing
import UniformTypeIdentifiers

/// A library whose photos' keywords are a dictionary.
@MainActor
private final class FakeKeywordLibrary: KeywordRewriting {
    let keywordLibraryID: String
    var photos: [String: [String]]
    /// Photos whose writes fail.
    var refused: Set<String> = []

    init(_ id: String, _ photos: [String: [String]]) {
        keywordLibraryID = id
        self.photos = photos
    }

    func photosGiven(_ keywords: Set<String>) async throws -> [String: [String]] {
        let folded = Set(keywords.map(SearchText.fold))
        return photos.filter { $0.value.contains { folded.contains(SearchText.fold($0)) } }
    }

    func keywords(ofPhotos ids: [String]) async throws -> [String: [String]] {
        photos.filter { ids.contains($0.key) }
    }

    func writeKeywords(_ keywords: [String: [String]]) async -> [String: any Error] {
        var failures: [String: any Error] = [:]
        for (id, wanted) in keywords {
            if refused.contains(id) {
                failures[id] = LibrarySourceError.editingFailed("refused")
            } else {
                photos[id] = wanted
            }
        }
        return failures
    }
}

@MainActor
struct KeywordOrganizerTests {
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

    @Test func aPhotoTakesItsKeywordsNewParentsAndLosesTheOldOnes() {
        var old = KeywordTree()
        old.move("Tit", under: "Birds")
        old.move("Robin", under: "Birds")
        old.move("Birds", under: "Animals")
        var new = old
        new.move("Tit", under: "Garden")

        #expect(new.keywords(["Tit", "Birds", "Animals"], afterMoving: "Tit", from: old) == ["Tit", "Garden"])
        // Birds stays for the robin, which is still under it, and Animals with it.
        #expect(new.keywords(["Tit", "Robin", "Birds", "Animals", "Winter"], afterMoving: "Tit", from: old)
            == ["Tit", "Robin", "Winter", "Garden", "Birds", "Animals"])
        // A photo that missed some of its parents gets them.
        #expect(old.withAncestors(["Tit"]) == ["Tit", "Birds", "Animals"])
    }

    @Test func movingAKeywordRewritesThePhotosOfEveryLibraryAndUndoingPutsThemBack() async throws {
        let store = KeywordTreeStore()
        let photos = FakeKeywordLibrary("photos", ["a": ["Tit"], "b": ["Robin", "Winter"], "c": ["Winter"]])
        let folder = FakeKeywordLibrary("folder", ["d": ["Blue tit"], "e": ["tit"]])
        let organizer = KeywordOrganizer(store: store) { [photos, folder] }
        let manager = makeUndoManager()

        try await step(manager) { try await organizer.move("Tit", under: "Birds", undoManager: manager) }
        try await step(manager) { try await organizer.move("Blue tit", under: "Tit", undoManager: manager) }
        #expect(store.tree.ancestors(of: "Blue tit") == ["Tit", "Birds"])
        #expect(photos.photos["a"] == ["Tit", "Birds"])
        #expect(photos.photos["b"] == ["Robin", "Winter"], "not under the keyword moved")
        #expect(folder.photos["d"] == ["Blue tit", "Tit", "Birds"])
        #expect(manager.undoActionName == "Move Keyword")

        // Birds under Animals: every photo under it, at any depth, takes Animals.
        try await step(manager) { try await organizer.move("Birds", under: "Animals", undoManager: manager) }
        #expect(photos.photos["a"] == ["Tit", "Birds", "Animals"])
        #expect(folder.photos["d"] == ["Blue tit", "Tit", "Birds", "Animals"])

        manager.undo()
        await organizer.waitUntilIdle()
        #expect(store.tree.parent(of: "Birds") == nil)
        #expect(photos.photos["a"] == ["Tit", "Birds"])
        #expect(folder.photos["d"] == ["Blue tit", "Tit", "Birds"])

        manager.redo()
        await organizer.waitUntilIdle()
        #expect(store.tree.parent(of: "Birds") == "Animals")
        #expect(folder.photos["d"] == ["Blue tit", "Tit", "Birds", "Animals"])

        // Back to the top: the parents go.
        try await step(manager) { try await organizer.move("Tit", under: nil, undoManager: manager) }
        #expect(photos.photos["a"] == ["Tit"])
        #expect(folder.photos["d"] == ["Blue tit", "Tit"])
        #expect(photos.photos["c"] == ["Winter"])
    }

    @Test func aNewKeywordIsFiledInsideAnotherAsOneUndoableStep() async throws {
        let store = KeywordTreeStore()
        let organizer = KeywordOrganizer(store: store) { [] }
        let manager = makeUndoManager()
        try await step(manager) { try await organizer.add("Owl", under: "Birds", undoManager: manager) }
        #expect(store.tree.parent(of: "Owl") == "Birds")
        #expect(manager.undoActionName == "New Keyword")
        manager.undo()
        await organizer.waitUntilIdle()
        #expect(store.tree.parent(of: "Owl") == nil)
    }

    @Test func aMoveThatIsNoneIsRefused() async throws {
        var tree = KeywordTree()
        tree.move("Tit", under: "Birds")
        let store = KeywordTreeStore(tree: tree)
        let organizer = KeywordOrganizer(store: store) { [] }
        #expect(!organizer.canMove("Tit", under: "Birds"), "already there")
        #expect(!organizer.canMove("Birds", under: "Tit"), "under its own child")
        #expect(!organizer.canMove("Tit", under: "Tit"))
        #expect(organizer.canMove("Tit", under: nil))
        let moved = try await organizer.move("Birds", under: "Tit", undoManager: nil)
        #expect(!moved)
        #expect(store.tree == tree)
    }

    @Test func aMoveNoPhotoCouldTakeChangesNothing() async throws {
        let store = KeywordTreeStore()
        let photos = FakeKeywordLibrary("photos", ["a": ["Tit"]])
        photos.refused = ["a"]
        let organizer = KeywordOrganizer(store: store) { [photos] }
        await #expect(throws: LibrarySourceError.self) {
            try await organizer.move("Tit", under: "Birds", undoManager: nil)
        }
        #expect(store.tree.parent(of: "Tit") == nil)
        #expect(photos.photos["a"] == ["Tit"])
    }

    @Test func aFolderRewritesTheSidecarsOfThePhotosGivenTheKeyword() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KeywordOrganizerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a.png", "b.png"] {
            let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            let destination = try #require(CGImageDestinationCreateWithURL(root.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil))
            try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
        }
        let source = try FolderLibrarySource(folder: CatalogFolder(bookmark: Data(), displayName: "Birds"), url: root, store: CatalogStore.inMemory(),
                                             previewCache: PreviewCache(directory: root.appendingPathComponent(".previews")))
        await source.load()
        for _ in 0 ..< 200 where source.assets.count < 2 || source.isScanning {
            try await Task.sleep(for: .milliseconds(5))
        }
        let assets = Array(source.assets)
        try #require(assets.count == 2)
        try await source.setKeywords(["Tit"], for: assets[0])
        try await source.setKeywords(["Winter"], for: assets[1])
        // A view listing nothing: the rewrite doesn't depend on what is listed.
        source.query.searchText = "nothing is called this"

        let store = KeywordTreeStore()
        let organizer = KeywordOrganizer(store: store) { [source] }
        try await organizer.move("Tit", under: "Birds", undoManager: nil)

        // The sidecars say it, which win over the catalog.
        let sidecars = try ["a.png", "b.png"].map { try Sidecar.read(forImageAt: root.appendingPathComponent($0))?.keywords ?? [] }
        #expect(Set(sidecars) == [["Tit", "Birds"], ["Winter"]])
        #expect(try await source.keywords(ofPhotos: [assets[0].id, assets[1].id]) == [assets[0].id: ["Tit", "Birds"], assets[1].id: ["Winter"]])
        #expect(try await source.photosGiven(["birds"]).keys.sorted() == [assets[0].id])
    }
}
