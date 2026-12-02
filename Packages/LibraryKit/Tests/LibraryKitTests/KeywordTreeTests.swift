import Foundation
@testable import LibraryKit
import Testing

/// The hierarchy of keywords, and the listing of the photos given one.
struct KeywordTreeTests {
    private var animals: KeywordTree {
        var tree = KeywordTree()
        tree.move("Birds", under: "Animals")
        tree.move("Tit", under: "Birds")
        tree.move("Robin", under: "Birds")
        tree.move("Cats", under: "Animals")
        return tree
    }

    @Test func tellsAncestorsAndDescendants() {
        let tree = animals
        #expect(tree.parent(of: "Tit") == "Birds")
        #expect(tree.ancestors(of: "Tit") == ["Birds", "Animals"])
        #expect(tree.ancestors(of: "Animals").isEmpty)
        #expect(tree.descendants(of: "Animals") == ["Birds", "Tit", "Robin", "Cats"])
        #expect(tree.descendants(of: "Birds") == ["Tit", "Robin"])
        #expect(tree.descendants(of: "Tit").isEmpty)
        #expect(tree.descendants(of: "Unknown").isEmpty)
    }

    @Test func aPhotoShowsTheKeywordsNoOtherSitsUnder() {
        let tree = animals
        #expect(tree.path(of: "Tit") == ["Animals", "Birds", "Tit"])
        #expect(tree.path(of: "Winter") == ["Winter"])
        #expect(tree.leaves(of: ["Tit", "Birds", "Animals", "Winter"]) == ["Tit", "Winter"])
        #expect(tree.leaves(of: ["Birds", "Animals"]) == ["Birds"])
        // What the panel shows gives back what the photo holds.
        #expect(tree.withAncestors(tree.leaves(of: ["Tit", "Birds", "Animals"])) == ["Tit", "Birds", "Animals"])
    }

    @Test func refusesToPutAKeywordUnderItselfOrItsDescendants() {
        var tree = animals
        let underItself = tree.move("Animals", under: "Animals")
        let underADescendant = tree.move("Animals", under: "Tit")
        #expect(!underItself && !underADescendant)
        #expect(tree == animals)
        let toTheTop = tree.move("Tit", under: nil)
        #expect(toTheTop && tree.parent(of: "Tit") == nil)
        let underWhatWasBelow = tree.move("Animals", under: "Tit")
        #expect(underWhatWasBelow)
        #expect(tree.ancestors(of: "Robin") == ["Birds", "Animals", "Tit"])
    }

    @Test func outlinesTheKeywordsInUseAndThoseItNames() {
        let outline = animals.outline(known: ["Tit", "winter", "Autumn", "Cats"])
        #expect(outline.map(\.name) == ["Animals", "Autumn", "winter"])
        let animals = try? #require(outline.first)
        #expect(animals?.children.map(\.name) == ["Birds", "Cats"])
        #expect(animals?.children.first?.children.map(\.name) == ["Robin", "Tit"])
    }

    @Test func outlinesKeywordsCaughtInALoopAtTheTop() throws {
        let data = Data(#"{"parents":{"A":"B","B":"A","C":"A"}}"#.utf8)
        let tree = try JSONDecoder().decode(KeywordTree.self, from: data)
        #expect(tree.ancestors(of: "C") == ["A", "B"])
        // Neither A nor B reaches the top: both show there, and C, under A, with them.
        let outline = tree.outline(known: [])
        #expect(outline.map(\.name) == ["A", "B", "C"])
    }

    @Test func aStoreKeepsTheTreeInItsFile() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("KeywordTree.json")

        let store = await KeywordTreeStore(fileURL: url)
        await store.load()
        await store.replace(with: animals)
        await store.settled()

        let reopened = await KeywordTreeStore(fileURL: url)
        await reopened.load()
        #expect(await reopened.tree == animals)
    }

    @Test func aFolderListsThePhotosGivenOneOfTheKeywords() async throws {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data([1]), displayName: "Birds")
        try await store.save(folder)
        func item(_ path: String, _ keywords: [String]) -> CatalogItem {
            var item = CatalogItem(folderID: folder.id, relativePath: path, fileType: "public.jpeg", fileSize: 1,
                                   contentModified: Date(timeIntervalSince1970: 1000))
            item.keywords = keywords
            return item
        }
        try await store.save([item("tit.jpg", ["Tit", "Birds"]), item("robin.jpg", ["Robin"]), item("titan.jpg", ["Titan"]),
                              item("ete.jpg", ["Été"]), item("none.jpg", [])])

        func listed(_ keywords: Set<String>?) async throws -> Set<String> {
            var query = LibraryQuery()
            query.keywordScope = keywords
            return try await Set(store.items(inFolder: folder.id, query: query).map(\.relativePath))
        }
        // Whole keywords only: "Tit" isn't found in "Titan".
        #expect(try await listed(["Tit"]) == ["tit.jpg"])
        #expect(try await listed(["Tit", "Robin"]) == ["tit.jpg", "robin.jpg"])
        #expect(try await listed(["ete"]) == ["ete.jpg"])
        #expect(try await listed([]).isEmpty)
        #expect(try await listed(nil).count == 5)
    }

    @Test func thePhotosIndexFindsThePhotosGivenOneOfTheKeywords() async throws {
        let store = try PhotosIndexStore(catalog: CatalogStore.inMemory())
        func entry(_ id: String) -> PhotosAssetEntry {
            PhotosAssetEntry(id: id, fileName: "\(id).jpg", captureDate: nil, isRAW: false)
        }
        try await store.save([entry("tit"), entry("titan"), entry("ete"), entry("none")],
                             keywords: ["tit": ["Tit", "Birds"], "titan": ["Titan"], "ete": ["Été"]])

        #expect(try await Set(#require(store.search("", keywords: ["Tit"]))) == ["tit"])
        #expect(try await Set(#require(store.search("", keywords: ["ETE", "birds"]))) == ["tit", "ete"])
        #expect(try await store.search("", keywords: []) == [])
        // With a search: both must hold.
        #expect(try await store.search("titan", keywords: ["Tit"]) == [])
    }

    @Test func aSourceInMemoryListsThePhotosGivenOneOfTheKeywords() {
        var query = LibraryQuery()
        query.keywordScope = ["Tit"]
        let tit = LibraryAsset(id: "a", pixelWidth: 1, pixelHeight: 1, creationDate: nil, isFavorite: false, keywords: ["tit"])
        let titan = LibraryAsset(id: "b", pixelWidth: 1, pixelHeight: 1, creationDate: nil, isFavorite: false, keywords: ["Titan"])
        #expect(query.matches(tit))
        #expect(!query.matches(titan))
        #expect(query.clearingFilters.keywordScope == ["Tit"])
    }

    @Test func theKeywordsInUseComeFromTheFoldersAndThePhotosLibrary() async throws {
        let catalog = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data([1]), displayName: "Birds")
        try await catalog.save(folder)
        var item = CatalogItem(folderID: folder.id, relativePath: "tit.jpg", fileType: "public.jpeg", fileSize: 1,
                               contentModified: Date(timeIntervalSince1970: 1000))
        item.keywords = ["Tit", "Birds"]
        try await catalog.save(item)
        try await PhotosIndexStore(catalog: catalog).save([PhotosAssetEntry(id: "p", fileName: "p.jpg", captureDate: nil, isRAW: false)],
                                                          keywords: ["p": ["Robin", "Birds"]])

        let list = await KeywordList(store: catalog)
        await list.start()
        for _ in 0 ..< 200 where await !list.isLoaded {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await list.keywords == ["Tit", "Birds", "Robin"])
    }

    /// The keywords of the Photos library sit in a table without rowid, whose changes SQLite doesn't
    /// tell: the index tells them itself.
    @Test func theKeywordsInUseFollowAKeywordGivenOrTakenInThePhotosLibrary() async throws {
        let catalog = try CatalogStore.inMemory()
        let index = PhotosIndexStore(catalog: catalog)
        let photo = PhotosAssetEntry(id: "p", fileName: "p.jpg", captureDate: nil, isRAW: false)
        try await index.save([photo], keywords: ["p": ["Robin"]])

        let list = await KeywordList(store: catalog)
        await list.start()
        for _ in 0 ..< 200 where await !list.isLoaded {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await index.save([photo], keywords: ["p": ["Robin", "Worldwide"]])
        for _ in 0 ..< 200 where await list.keywords != ["Robin", "Worldwide"] {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await list.keywords == ["Robin", "Worldwide"])

        try await index.delete(ids: ["p"])
        for _ in 0 ..< 200 where await !list.keywords.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await list.keywords.isEmpty)
    }
}
