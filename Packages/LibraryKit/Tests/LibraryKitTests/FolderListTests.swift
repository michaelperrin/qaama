import Foundation
import GRDB
@testable import LibraryKit
import Testing

/// The folders the user added outlive the catalog, and a catalog a newer build migrated is left
/// as it is.
@MainActor
struct FolderListTests {
    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolderListTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base.appendingPathComponent("Photos"), withIntermediateDirectories: true)
        return base
    }

    @Test func aCatalogMigratedFurtherByANewerBuildIsNeitherOpenedNorErased() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let url = base.appendingPathComponent("catalog.sqlite")
        let folder = CatalogFolder(bookmark: Data([1]), displayName: "Jonna")
        try await CatalogStore(url: url).save(folder)
        // A migration this build doesn't know, as a build of another branch leaves it.
        try await DatabaseQueue(path: url.path(percentEncoded: false)).write { db in
            try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99-from-the-future')")
        }

        #expect(throws: CatalogStoreError.self) { try CatalogStore(url: url) }
        let folders = try await DatabaseQueue(path: url.path(percentEncoded: false)).read { db in try String.fetchAll(db, sql: "SELECT displayName FROM folder") }
        #expect(folders == ["Jonna"], "the file is as the newer build left it")
    }

    @Test func theFoldersComeBackIntoAnEmptiedCatalog() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let list = FolderList(fileURL: base.appendingPathComponent("Folders.json"))
        let first = try LibraryCatalog(store: CatalogStore.inMemory(), previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")),
                                       folderList: list)
        await first.load()
        let added = try await first.addFolder(base.appendingPathComponent("Photos"))
        #expect(await list.load()?.map(\.id) == [added.id])

        // The catalog is gone (erased, rebuilt): the list brings the folder back, under its identifier.
        let emptied = try CatalogStore.inMemory()
        let second = LibraryCatalog(store: emptied, previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")),
                                    folderList: FolderList(fileURL: base.appendingPathComponent("Folders.json")))
        await second.load()
        #expect(second.folders.map(\.id) == [added.id])
        #expect(try await emptied.folders().map(\.id) == [added.id], "the catalog has the folder's row again, which its photos hang on")

        try await second.removeFolder(#require(second.folders.first))
        #expect(await list.load()?.isEmpty == true)
    }

    @Test func withoutAListTheCatalogsFoldersAreTakenOnce() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = try CatalogStore.inMemory()
        let photos = base.appendingPathComponent("Photos")
        try await store.save(CatalogFolder(bookmark: SecurityBookmark.make(for: photos), displayName: "Photos"))
        let list = FolderList(fileURL: base.appendingPathComponent("Folders.json"))
        #expect(await list.load() == nil)

        let catalog = LibraryCatalog(store: store, previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")), folderList: list)
        await catalog.load()
        #expect(catalog.folders.map(\.displayName) == ["Photos"])
        #expect(await list.load()?.map(\.displayName) == ["Photos"])
    }
}
