import Foundation
@testable import LibraryKit
import Testing

struct LibraryQueryTests {
    private func asset(_ id: String, rating: Int = 0, flag: ItemFlag = .none, edited: Bool = false, favorite: Bool = false,
                       keywords: [String] = [], date: TimeInterval = 0) -> LibraryAsset
    {
        LibraryAsset(id: id, pixelWidth: 1, pixelHeight: 1, creationDate: Date(timeIntervalSince1970: date), isFavorite: favorite,
                     rating: rating, flag: flag, keywords: keywords, hasEdit: edited)
    }

    @Test func defaultQueryIsUnfilteredAndNewestFirst() {
        let query = LibraryQuery()
        #expect(query.isUnfiltered)
        let old = asset("old", date: 1), new = asset("new", date: 2)
        #expect([old, new].sorted(by: query.areInIncreasingOrder).map(\.id) == ["new", "old"])
    }

    @Test func theChronologicalOrderTurnsTheDatesOnly() {
        let oldest = LibraryQuery().ordered(.oldestFirst)
        #expect(oldest.ascending && oldest.listsNewestLast)
        #expect(!oldest.ordered(.newestFirst).ascending)
        var byModification = LibraryQuery()
        byModification.sort = .modificationDate
        #expect(byModification.ordered(.oldestFirst).listsNewestLast)
        // A sort that isn't by date keeps the order its Sort menu gave it.
        var byName = LibraryQuery()
        byName.sort = .fileName
        byName.ascending = true
        #expect(byName.ordered(.newestFirst).ascending)
        #expect(!byName.listsNewestLast)
    }

    @Test func aGroupOfPhotosIsAScopeThatClearingFiltersKeeps() {
        var query = LibraryQuery()
        query.onlyAssetIDs = ["a"]
        query.folderPath = "Trip"
        query.sort = .rating
        #expect(query.isUnfiltered)
        #expect(query.matches(asset("a")) && !query.matches(asset("b")))

        query.filters.rating = .atLeast(3)
        query.searchText = "sea"
        #expect(!query.isUnfiltered)
        let cleared = query.clearingFilters
        #expect(cleared.isUnfiltered && cleared.onlyAssetIDs == ["a"] && cleared.folderPath == "Trip" && cleared.sort == .rating)
    }

    @Test func filtersInMemory() {
        var query = LibraryQuery()
        query.filters.rating = .atLeast(3)
        #expect(query.matches(asset("a", rating: 3)) && !query.matches(asset("b", rating: 2)))
        query = LibraryQuery()
        query.filters.flag = .notRejected
        #expect(query.matches(asset("a")) && !query.matches(asset("b", flag: .rejected)))
        query = LibraryQuery()
        query.filters.edits = .edited
        #expect(!query.matches(asset("a")) && query.matches(asset("b", edited: true)))
        query.filters.edits = .notEdited
        #expect(query.matches(asset("a")) && !query.matches(asset("b", edited: true)))
        query = LibraryQuery()
        query.searchText = "LAPL"
        #expect(query.matches(asset("a", keywords: ["Lapland"])) && !query.matches(asset("b", keywords: ["sea"])))
        #expect(!query.isUnfiltered)
        // Same rule as the catalog: every word, anywhere, without accents.
        query.searchText = "ete land"
        #expect(query.matches(asset("a", keywords: ["Lapland", "Été"])) && !query.matches(asset("b", keywords: ["Lapland"])))
    }

    @Test func catalogStatementReflectsTheQuery() async throws {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data(), displayName: "Q")
        try await store.save(folder)
        var a = CatalogItem(folderID: folder.id, relativePath: "b-sky.jpg", fileType: "public.jpeg", fileSize: 1, contentModified: Date(timeIntervalSince1970: 10), isRAW: true)
        a.rating = 4; a.flag = .picked; a.hasEdit = true; a.keywords = ["sky"]; a.captureDate = Date(timeIntervalSince1970: 10)
        var b = CatalogItem(folderID: folder.id, relativePath: "a-sea.jpg", fileType: "public.jpeg", fileSize: 1, contentModified: Date(timeIntervalSince1970: 20))
        b.rating = 1; b.flag = .rejected; b.captureDate = Date(timeIntervalSince1970: 20)
        try await store.save([a, b])

        var query = LibraryQuery()
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["a-sea.jpg", "b-sky.jpg"])
        query.ascending = true
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["b-sky.jpg", "a-sea.jpg"])
        query = LibraryQuery(); query.sort = .fileName; query.ascending = true
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["a-sea.jpg", "b-sky.jpg"])
        query = LibraryQuery(); query.sort = .rating
        #expect(try await store.items(inFolder: folder.id, query: query).first?.fileName == "b-sky.jpg")
        query = LibraryQuery(); query.filters.rating = .atLeast(2)
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["b-sky.jpg"])
        query = LibraryQuery(); query.filters.flag = .notRejected
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["b-sky.jpg"])
        query = LibraryQuery(); query.filters.edits = .edited; query.filters.fileTypes = [.raw]
        #expect(try await store.items(inFolder: folder.id, query: query).count == 1)
        query = LibraryQuery(); query.filters.edits = .notEdited
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["a-sea.jpg"])
        query = LibraryQuery(); query.searchText = "sea"
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["a-sea.jpg"])
        query = LibraryQuery(); query.searchText = "sk"
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["b-sky.jpg"])
        // Any part of the name, and a search combined with a filter.
        query = LibraryQuery(); query.searchText = "-s jpg"
        #expect(try await store.items(inFolder: folder.id, query: query).count == 2)
        query.filters.rating = .atLeast(2)
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.fileName) == ["b-sky.jpg"])
    }
}

struct LibraryQueryScopeTests {
    private func asset(_ id: String) -> LibraryAsset {
        LibraryAsset(id: id, pixelWidth: 10, pixelHeight: 10, creationDate: nil, isFavorite: false)
    }

    @Test func thePhotosOfAnImportAreAScopeOfTheirOwnThatAMapGroupIsCutOutOf() {
        var query = LibraryQuery()
        #expect(query.scopedAssetIDs == nil)
        query.fixedAssetIDs = ["a", "b", "c"]
        #expect(query.scopedAssetIDs == ["a", "b", "c"])
        #expect(query.matches(asset("a")))
        #expect(!query.matches(asset("z")))
        // A group opened from the map, then left: the import's photos are still all there is.
        query.onlyAssetIDs = ["b", "z"]
        #expect(query.scopedAssetIDs == ["b"])
        query.onlyAssetIDs = nil
        #expect(query.scopedAssetIDs == ["a", "b", "c"])
        // Clearing the filters keeps both scopes, and neither counts as a filter.
        query.onlyAssetIDs = ["b"]
        #expect(query.clearingFilters.scopedAssetIDs == ["b"])
        #expect(query.isUnfiltered)
        // An import whose files aren't found yet lists nothing, not everything.
        query = LibraryQuery()
        query.fixedAssetIDs = []
        #expect(!query.matches(asset("a")))
    }
}
