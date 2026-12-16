import Foundation
@testable import LibraryKit
import Testing

@MainActor
struct PhotosAlbumEditorTests {
    /// An editor on an empty library, with settings of its own so the last album doesn't leak between tests.
    private func makeEditor(_ library: FakeAlbumLibrary = FakeAlbumLibrary()) -> (PhotosAlbumEditor, FakeAlbumLibrary, UserDefaults, String) {
        let suite = "PhotosAlbumEditorTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (PhotosAlbumEditor(library: library, defaults: defaults), library, defaults, suite)
    }

    /// An undo manager that groups by hand: tests have no run loop to close an event's group.
    private func makeUndoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    /// Makes a change as one undo group, as an event of the run loop would.
    @discardableResult
    private func step<T>(_ manager: UndoManager, _ change: () async throws -> T) async rethrows -> T {
        manager.beginUndoGrouping()
        defer { manager.endUndoGrouping() }
        return try await change()
    }

    @Test func creatingAnAlbumWithPhotosIsUndoneByDeletingItAndRedoneAsANewAlbum() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = makeUndoManager()

        let id = try await step(manager) {
            try await editor.createAlbum(titled: "Iceland", containing: ["a", "b"], undoManager: manager)
        }
        #expect(await library.albums[id] == PhotosAlbumContent(title: "Iceland", assetIDs: ["a", "b"]))
        #expect(editor.lastAlbumID == id, "an album created from photos is where the next ones go")
        #expect(manager.undoActionName == "New Album")

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.albums.isEmpty)
        #expect(manager.redoActionName == "New Album")

        manager.redo()
        await editor.waitUntilIdle()
        let again = try #require(await library.albumID(titled: "Iceland"))
        #expect(again != id, "Photos gives a new identifier")
        #expect(await library.assetIDs(inAlbum: again) == ["a", "b"])
        #expect(editor.lastAlbumID == again, "the last album follows the album created again")

        // And the redo can be undone in turn, on the new identifier.
        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.albums.isEmpty)
    }

    @Test func anEmptyAlbumDoesNotBecomeTheLastAlbum() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let id = try await editor.createAlbum(titled: "Empty", inFolder: folder, undoManager: nil)
        #expect(await library.albums[id]?.folderID == folder)
        #expect(editor.lastAlbumID == nil)
    }

    @Test func addingPhotosSkipsThoseAlreadyThereAndUndoOnlyTakesOutWhatWasAdded() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = try await editor.createAlbum(titled: "Best of", containing: ["a"], undoManager: nil)
        let manager = makeUndoManager()

        let added = try await step(manager) { try await editor.add(["a", "b", "c"], toAlbum: id, undoManager: manager) }
        #expect(added == 2)
        #expect(await library.assetIDs(inAlbum: id) == ["a", "b", "c"])
        #expect(manager.undoActionName == "Add to Album")

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.assetIDs(inAlbum: id) == ["a"], "the photo that was already in the album stays")

        manager.redo()
        await editor.waitUntilIdle()
        #expect(await library.assetIDs(inAlbum: id) == ["a", "b", "c"])

        // Nothing to add: nothing to undo either, but the album is still the last one used.
        // No group opened by hand here: an empty one would count as something to undo.
        let idle = UndoManager()
        #expect(try await editor.add(["a"], toAlbum: id, undoManager: idle) == 0)
        #expect(!idle.canUndo)
        #expect(editor.lastAlbumID == id)
    }

    @Test func photosMovedInOrOutOfAnAlbumAreToldToTheList() async throws {
        let suite = "PhotosAlbumEditorTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = FakeAlbumLibrary()
        let list = PhotosAlbumList(tree: [])
        let editor = PhotosAlbumEditor(library: library, list: list, defaults: defaults)
        let manager = makeUndoManager()
        let id = try await editor.createAlbum(titled: "Iceland", containing: ["a"], undoManager: nil)
        let created = list.contentVersion

        try await step(manager) { try await editor.add(["a"], toAlbum: id, undoManager: manager) }
        #expect(list.contentVersion == created, "already there: nothing moved")
        try await step(manager) { try await editor.add(["b"], toAlbum: id, undoManager: manager) }
        #expect(list.contentVersion == created + 1)
        manager.undo()
        await editor.waitUntilIdle()
        #expect(list.contentVersion == created + 2, "an undo moves photos too")
        try await editor.remove(["a"], fromAlbum: id, undoManager: nil)
        #expect(list.contentVersion == created + 3)
    }

    @Test func theLastAlbumIsRememberedAcrossLaunches() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = try await editor.createAlbum(titled: "First", undoManager: nil)
        let second = try await editor.createAlbum(titled: "Second", undoManager: nil)
        try await editor.add(["a"], toAlbum: first, undoManager: nil)
        try await editor.add(["a"], toAlbum: second, undoManager: nil)
        #expect(editor.lastAlbumID == second)

        let relaunched = PhotosAlbumEditor(library: library, defaults: defaults)
        #expect(relaunched.lastAlbumID == second)
    }

    @Test func removingPhotosIsUndoneByPuttingThemBack() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = try await editor.createAlbum(titled: "Best of", containing: ["a", "b", "c"], undoManager: nil)
        let manager = makeUndoManager()

        let removed = try await step(manager) { try await editor.remove(["b", "z"], fromAlbum: id, undoManager: manager) }
        #expect(removed == 1, "a photo that isn't in the album isn't removed")
        #expect(await library.assetIDs(inAlbum: id) == ["a", "c"])
        #expect(manager.undoActionName == "Remove from Album")

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.assetIDs(inAlbum: id) == ["a", "c", "b"], "back, at the end of the album")

        manager.redo()
        await editor.waitUntilIdle()
        #expect(await library.assetIDs(inAlbum: id) == ["a", "c"])
    }

    @Test func aDeletedAlbumComesBackWithItsTitleFolderAndPhotos() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let id = try await editor.createAlbum(titled: "Iceland", inFolder: folder, containing: ["a", "b"], undoManager: nil)
        let manager = makeUndoManager()

        try await step(manager) { try await editor.deleteAlbum(id: id, undoManager: manager) }
        #expect(await library.albums.isEmpty)
        #expect(manager.undoActionName == "Delete Album")

        manager.undo()
        await editor.waitUntilIdle()
        let restored = try #require(await library.albumID(titled: "Iceland"))
        #expect(await library.albums[restored] == PhotosAlbumContent(title: "Iceland", folderID: folder, assetIDs: ["a", "b"]))

        manager.redo()
        await editor.waitUntilIdle()
        #expect(await library.albums.isEmpty)
    }

    @Test func earlierStepsFollowAnAlbumCreatedAgainByAnUndo() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = try await editor.createAlbum(titled: "Iceland", containing: ["a"], undoManager: nil)
        let manager = makeUndoManager()
        try await step(manager) { try await editor.add(["b"], toAlbum: id, undoManager: manager) }
        try await step(manager) { try await editor.deleteAlbum(id: id, undoManager: manager) }

        // Undo the deletion, then the addition, without waiting in between: the album the second undo
        // acts on doesn't exist yet when it is asked for.
        manager.undo()
        manager.undo()
        await editor.waitUntilIdle()
        let restored = try #require(await library.albumID(titled: "Iceland"))
        #expect(restored != id)
        #expect(await library.assetIDs(inAlbum: restored) == ["a"], "the addition was undone in the album created again")
        #expect(editor.lastAlbumID == restored)

        // Adding to the album by the identifier it had before still reaches it.
        try await editor.add(["c"], toAlbum: id, undoManager: nil)
        #expect(await library.assetIDs(inAlbum: restored) == ["a", "c"])
    }

    @Test func undosAndRedosRunInTheOrderTheyWereAskedFor() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = makeUndoManager()
        let id = try await step(manager) { try await editor.createAlbum(titled: "Iceland", containing: ["a"], undoManager: manager) }

        manager.undo()
        manager.redo()
        manager.undo()
        manager.redo()
        await editor.waitUntilIdle()
        #expect(await library.journal == ["create \(id)", "delete \(id)", "create album-2", "delete album-2", "create album-3"])
        #expect(await library.assetIDs(inAlbum: "album-3") == ["a"])
    }

    @Test func aNewFolderIsUndoneOnlyWhileItIsEmpty() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = makeUndoManager()
        let parent = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let folder = try await step(manager) { try await editor.createFolder(titled: "2026", inFolder: parent, undoManager: manager) }
        #expect(await library.folders[folder]?.parentID == parent)
        #expect(manager.undoActionName == "New Folder")

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.folders[folder] == nil)

        manager.redo()
        await editor.waitUntilIdle()
        let again = try #require(await library.folders.first { $0.value.title == "2026" }?.key)
        #expect(await library.folders[again]?.parentID == parent)

        // An album made in it since, outside the undo stack (in Photos, say): the folder is kept.
        let album = try await editor.createAlbum(titled: "Iceland", inFolder: folder, undoManager: nil)
        #expect(await library.albums[album]?.folderID == again, "the folder's former identifier still reaches it")
        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.folders[again] != nil)
        #expect(await library.albums[album] != nil)
    }

    @Test func renamingAnAlbumOrAFolderIsUndoneAndRedone() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = makeUndoManager()
        let folder = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let album = try await editor.createAlbum(titled: "Untitled Album", inFolder: folder, containing: ["a"], undoManager: nil)

        try await step(manager) { try await editor.rename(album, isFolder: false, to: "  Iceland ", undoManager: manager) }
        #expect(await library.albums[album]?.title == "Iceland")
        #expect(manager.undoActionName == "Rename Album")
        try await step(manager) { try await editor.rename(folder, isFolder: true, to: "Travels", undoManager: manager) }
        #expect(await library.folders[folder]?.title == "Travels")
        #expect(manager.undoActionName == "Rename Folder")

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.folders[folder]?.title == "Trips")
        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.albums[album]?.title == "Untitled Album")
        #expect(await library.albums[album]?.assetIDs == ["a"], "renaming leaves the photos alone")

        manager.redo()
        await editor.waitUntilIdle()
        #expect(await library.albums[album]?.title == "Iceland")
    }

    @Test func aBlankOrUnchangedTitleLeavesNothingToUndo() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = UndoManager()
        let album = try await editor.createAlbum(titled: "Iceland", undoManager: nil)
        try await editor.rename(album, isFolder: false, to: "   ", undoManager: manager)
        try await editor.rename(album, isFolder: false, to: "Iceland", undoManager: manager)
        #expect(await library.albums[album]?.title == "Iceland")
        #expect(!manager.canUndo)
    }

    @Test func renamingAnAlbumDeletedAndBroughtBackReachesItsNewIdentifier() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = makeUndoManager()
        let album = try await editor.createAlbum(titled: "Iceland", undoManager: nil)
        try await step(manager) { try await editor.deleteAlbum(id: album, undoManager: manager) }
        manager.undo()
        await editor.waitUntilIdle()
        let again = try #require(await library.albumID(titled: "Iceland"))
        #expect(again != album)
        try await editor.rename(album, isFolder: false, to: "Reykjavík", undoManager: nil)
        #expect(await library.albums[again]?.title == "Reykjavík")
    }

    @Test func aFolderIsDeletedWithEverythingInItAndUndoingBringsItAllBackInPlace() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = makeUndoManager()
        let before = try await editor.createAlbum(titled: "Before", undoManager: nil)
        let trips = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let after = try await editor.createAlbum(titled: "After", undoManager: nil)
        let iceland = try await editor.createAlbum(titled: "Iceland", inFolder: trips, containing: ["a", "b"], undoManager: nil)
        let year = try await editor.createFolder(titled: "2026", inFolder: trips, undoManager: nil)
        let japan = try await editor.createAlbum(titled: "Japan", inFolder: year, containing: ["c"], undoManager: nil)
        try await editor.add(["d"], toAlbum: japan, undoManager: nil)
        #expect(editor.lastAlbumID == japan)

        try await step(manager) { try await editor.deleteFolder(id: trips, undoManager: manager) }
        #expect(manager.undoActionName == "Delete Folder")
        #expect(await library.folders.isEmpty)
        #expect(await library.albums.keys.sorted() == [after, before].sorted(), "the albums inside went with it")

        manager.undo()
        await editor.waitUntilIdle()
        let folder = try #require(await library.folders.first { $0.value.title == "Trips" }?.key)
        #expect(await library.children(of: nil) == [before, folder, after], "back between its neighbors")
        let inside = await library.children(of: folder)
        #expect(inside.count == 2)
        let newIceland = try #require(await library.albumID(titled: "Iceland"))
        #expect(await library.assetIDs(inAlbum: newIceland) == ["a", "b"])
        let newJapan = try #require(await library.albumID(titled: "Japan"))
        #expect(await library.albums[newJapan]?.folderID == inside.last)
        #expect(await library.assetIDs(inAlbum: newJapan) == ["c", "d"])
        #expect(editor.lastAlbumID == newJapan, "the last album follows its new identifier")

        // Steps made before the deletion still reach what was created again.
        try await editor.add(["e"], toAlbum: iceland, undoManager: nil)
        #expect(await library.assetIDs(inAlbum: newIceland) == ["a", "b", "e"])

        manager.redo()
        await editor.waitUntilIdle()
        #expect(await library.folders.isEmpty)
        manager.undo()
        await editor.waitUntilIdle()
        let again = try #require(await library.albumID(titled: "Iceland"))
        #expect(await library.assetIDs(inAlbum: again) == ["a", "b", "e"])
    }

    @Test func aFolderHoldingASmartAlbumIsNotDeleted() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = UndoManager()
        let folder = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let inner = try await editor.createFolder(titled: "2026", inFolder: folder, undoManager: nil)
        let smart = try await editor.createAlbum(titled: "Recent", inFolder: inner, undoManager: nil)
        await library.markSmart(smart)
        await #expect(throws: PhotosAlbumError.cannotRestore(folder: "Trips", album: "Recent")) {
            try await editor.deleteFolder(id: folder, undoManager: manager)
        }
        #expect(await library.folders[folder] != nil)
        #expect(await library.albums[smart] != nil)
        #expect(!manager.canUndo)
    }

    @Test func aFailedChangeIsReportedAndLeavesNothingToUndo() async throws {
        let (editor, _, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        // No group opened by hand here: an empty one would count as something to undo.
        let manager = UndoManager()
        await #expect(throws: PhotosAlbumError.albumUnavailable) {
            try await editor.add(["a"], toAlbum: "gone", undoManager: manager)
        }
        await #expect(throws: PhotosAlbumError.folderUnavailable) {
            try await editor.createAlbum(titled: "Lost", inFolder: "gone", undoManager: manager)
        }
        #expect(!manager.canUndo)
        #expect(editor.lastAlbumID == nil)

        // A change after a failed one still runs: the queue isn't stuck.
        let id = try await editor.createAlbum(titled: "Fine", undoManager: nil)
        #expect(try await editor.add(["a"], toAlbum: id, undoManager: nil) == 1)
    }

    @Test func movingAnAlbumUpInItsFolderIsUndoneAndRedone() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let a = try await editor.createAlbum(titled: "A", inFolder: folder, undoManager: nil)
        let b = try await editor.createAlbum(titled: "B", inFolder: folder, undoManager: nil)
        let c = try await editor.createAlbum(titled: "C", inFolder: folder, undoManager: nil)
        let manager = makeUndoManager()

        try await step(manager) {
            try await editor.move(PhotosAlbumMove(id: c, isFolder: false, place: PhotosAlbumPlace(folderID: folder, nextID: a)), undoManager: manager)
        }
        #expect(await library.children(of: folder) == [c, a, b])
        #expect(manager.undoActionName == "Move Album")

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.children(of: folder) == [a, b, c])

        manager.redo()
        await editor.waitUntilIdle()
        #expect(await library.children(of: folder) == [c, a, b])
    }

    @Test func movingAFolderIntoAnotherOneIsUndoneBackToItsPlace() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let trips = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let iceland = try await editor.createFolder(titled: "Iceland", undoManager: nil)
        let album = try await editor.createAlbum(titled: "Best of", inFolder: iceland, undoManager: nil)
        let last = try await editor.createAlbum(titled: "Last", undoManager: nil)
        let manager = makeUndoManager()

        try await step(manager) {
            try await editor.move(PhotosAlbumMove(id: iceland, isFolder: true, place: PhotosAlbumPlace(folderID: trips, nextID: nil)),
                                  undoManager: manager)
        }
        #expect(await library.children(of: nil) == [trips, last])
        #expect(await library.children(of: trips) == [iceland])
        #expect(await library.children(of: iceland) == [album], "a folder moves with what it holds")
        #expect(await library.folders[iceland]?.parentID == trips)
        #expect(manager.undoActionName == "Move Folder")

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.children(of: nil) == [trips, iceland, last], "back between the same neighbors")
        #expect(await library.children(of: trips).isEmpty)
    }

    @Test func anAlbumTakenOutOfItsFolderGoesBackIntoItOnUndo() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = try await editor.createFolder(titled: "Trips", undoManager: nil)
        let first = try await editor.createAlbum(titled: "First", inFolder: folder, undoManager: nil)
        let second = try await editor.createAlbum(titled: "Second", inFolder: folder, undoManager: nil)
        let manager = makeUndoManager()

        try await step(manager) {
            try await editor.move(PhotosAlbumMove(id: first, isFolder: false, place: PhotosAlbumPlace(folderID: nil, nextID: folder)),
                                  undoManager: manager)
        }
        #expect(await library.children(of: nil) == [first, folder])
        #expect(await library.albums[first]?.folderID == nil)

        manager.undo()
        await editor.waitUntilIdle()
        #expect(await library.children(of: folder) == [first, second])
        #expect(await library.albums[first]?.folderID == folder)
    }

    @Test func aFolderMovedIntoAFolderItHoldsIsRefusedAndLeavesNothingToUndo() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let outer = try await editor.createFolder(titled: "Outer", undoManager: nil)
        let inner = try await editor.createFolder(titled: "Inner", inFolder: outer, undoManager: nil)
        // No group opened by hand: an empty one would count as something to undo.
        let manager = UndoManager()

        await #expect(throws: PhotosAlbumError.folderIntoItself) {
            try await editor.move(PhotosAlbumMove(id: outer, isFolder: true, place: PhotosAlbumPlace(folderID: inner, nextID: nil)),
                                  undoManager: manager)
        }
        #expect(await library.children(of: nil) == [outer])
        #expect(!manager.canUndo)
    }

    @Test func aMoveToWhereItAlreadyIsLeavesNothingToUndo() async throws {
        let (editor, library, defaults, suite) = makeEditor()
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = try await editor.createAlbum(titled: "A", undoManager: nil)
        let b = try await editor.createAlbum(titled: "B", undoManager: nil)
        // No group opened by hand: an empty one would count as something to undo.
        let manager = UndoManager()

        try await editor.move(PhotosAlbumMove(id: a, isFolder: false, place: PhotosAlbumPlace(folderID: nil, nextID: b)), undoManager: manager)
        #expect(await library.children(of: nil) == [a, b])
        #expect(!manager.canUndo)
    }
}
