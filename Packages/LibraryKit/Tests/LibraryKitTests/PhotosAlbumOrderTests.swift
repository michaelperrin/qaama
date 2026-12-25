import Foundation
@testable import LibraryKit
import Testing

@MainActor
struct PhotosAlbumOrderTests {
    private static func album(_ title: String) -> PhotosAlbumNode {
        .album(PhotosAlbum(id: title, title: title, kind: .user, estimatedCount: 0))
    }

    /// In the order of Photos.
    private static let tree: [PhotosAlbumNode] = [
        album("Trip 10"),
        .folder(id: "folder", title: "Family", children: [album("b"), album("A")]),
        album("Trip 2"),
        album("été"),
    ]

    private static let dates: [String: Date] = [
        "Trip 10": Date(timeIntervalSince1970: 100),
        "folder": Date(timeIntervalSince1970: 300),
        "été": Date(timeIntervalSince1970: 200),
    ]

    private func withDefaults(_ body: (UserDefaults) async throws -> Void) async rethrows {
        let suite = "PhotosAlbumOrderTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(defaults)
    }

    private func titles(_ list: PhotosAlbumList) -> [String] {
        list.tree.map(\.title)
    }

    private func titlesInFolder(_ list: PhotosAlbumList) -> [String]? {
        list.tree.first { $0.id == "folder" }?.children?.map(\.title)
    }

    @Test func eachLevelIsSortedOnItsOwn() async {
        await withDefaults { defaults in
            let list = PhotosAlbumList(tree: Self.tree, modificationDates: Self.dates, defaults: defaults)
            #expect(list.order(in: nil) == .custom)
            #expect(titles(list) == ["Trip 10", "Family", "Trip 2", "été"])

            list.setOrder(.name, in: nil)
            #expect(titles(list) == ["été", "Family", "Trip 2", "Trip 10"], "as the Finder sorts names, folders among albums")
            #expect(titlesInFolder(list) == ["b", "A"], "the folder keeps its own order")

            list.setOrder(.name, in: "folder")
            #expect(titlesInFolder(list) == ["A", "b"])
        }
    }

    @Test func byDateTheLastModifiedComesFirstAndTheUndatedLast() async {
        await withDefaults { defaults in
            let list = PhotosAlbumList(tree: Self.tree, modificationDates: Self.dates, defaults: defaults)
            list.setOrder(.dateModified, in: nil)
            #expect(titles(list) == ["Family", "été", "Trip 10", "Trip 2"])
        }
    }

    @Test func theCustomOrderComesBackAsPhotosKeepsIt() async {
        await withDefaults { defaults in
            let list = PhotosAlbumList(tree: Self.tree, modificationDates: Self.dates, defaults: defaults)
            list.setOrder(.name, in: nil)
            list.setOrder(.custom, in: nil)
            #expect(list.tree == Self.tree)
        }
    }

    @Test func theOrderIsKeptAcrossLaunches() async {
        await withDefaults { defaults in
            PhotosAlbumList(tree: Self.tree, defaults: defaults).setOrder(.name, in: "folder")
            let reopened = PhotosAlbumList(tree: Self.tree, defaults: defaults)
            #expect(reopened.order(in: "folder") == .name)
            #expect(reopened.order(in: nil) == .custom)
            #expect(titlesInFolder(reopened) == ["A", "b"])
        }
    }

    @Test func aFolderBroughtBackByAnUndoKeepsItsOrder() async throws {
        try await withDefaults { defaults in
            let library = FakeAlbumLibrary()
            let list = PhotosAlbumList(tree: [], defaults: defaults)
            let editor = PhotosAlbumEditor(library: library, list: list, defaults: defaults)
            let folder = try await editor.createFolder(titled: "Trips", undoManager: nil)
            list.setOrder(.dateModified, in: folder)
            let manager = UndoManager()
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            try await editor.deleteFolder(id: folder, undoManager: manager)
            manager.endUndoGrouping()

            manager.undo()
            await editor.waitUntilIdle()
            let restored = try #require(await library.children(of: nil).first)
            #expect(restored != folder)
            #expect(list.order(in: restored) == .dateModified)
        }
    }
}
