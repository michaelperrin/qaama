import Foundation
@testable import LibraryKit
import Testing

struct OrientationFilterTests {
    /// A landscape photo, a portrait one, a square one, and one whose size isn't read yet.
    private let sizes: [(name: String, width: Int?, height: Int?)] = [
        ("camera", 6000, 4000), ("phone", 3024, 4032), ("square", 2000, 2000), ("unread", nil, nil),
    ]

    private let expected: [OrientationFilter: Set<String>] = [
        .landscape: ["camera"], .portrait: ["phone"], .square: ["square"],
    ]

    @Test func inMemory() {
        for (filter, expected) in expected {
            let found = sizes.filter { filter.matches(width: $0.width ?? 0, height: $0.height ?? 0) }.map(\.name)
            #expect(Set(found) == expected, "\(filter)")
        }
    }

    @Test func aFolderListsTheOrientationAsked() async throws {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data(), displayName: "Trip")
        try await store.save(folder)
        try await store.save(sizes.map { size in
            var item = CatalogItem(folderID: folder.id, relativePath: "\(size.name).jpg", fileType: "public.jpeg", fileSize: 1,
                                   contentModified: Date(timeIntervalSince1970: 10))
            item.pixelWidth = size.width
            item.pixelHeight = size.height
            return item
        })
        for (filter, expected) in expected {
            var query = LibraryQuery()
            query.filters.orientation = filter
            let names = try await Set(store.items(inFolder: folder.id, query: query).map { ($0.fileName as NSString).deletingPathExtension })
            #expect(names == expected, "\(filter)")
        }
    }

    @Test func thePhotosPredicateListsTheOrientationAsked() throws {
        let library: [NSDictionary] = sizes.map { size in
            ["localIdentifier": size.name, "mediaType": 1, "pixelWidth": size.width ?? 0, "pixelHeight": size.height ?? 0]
        }
        for (filter, expected) in expected {
            var query = LibraryQuery()
            query.filters.orientation = filter
            let predicate = try #require(PhotosFetchPredicate.make(query: query, native: [.orientation], index: nil))
            let found = library.filter { predicate.evaluate(with: $0) }.compactMap { $0["localIdentifier"] as? String }
            #expect(Set(found) == expected, "\(filter)")
        }
        // Where PhotoKit refuses to compare the edges, the filter isn't asked of it.
        var query = LibraryQuery()
        query.filters.orientation = .portrait
        let predicate = try #require(PhotosFetchPredicate.make(query: query, native: [.pixelSize], index: nil))
        #expect(!predicate.predicateFormat.contains("pixelWidth"))
    }

    @Test func settingsKeepTheOrientationWhileUnchecked() throws {
        var settings = LibraryFilterSettings()
        settings.orientation = .portrait
        #expect(settings.filters().orientation == nil && !settings.hasChoices)
        settings.filtersOrientation = true
        #expect(settings.filters().orientation == .portrait && settings.hasChoices)

        let decoded = try JSONDecoder().decode(LibraryFilterSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
        let shown = LibraryFilterSettings(showing: settings.filters())
        #expect(shown.filtersOrientation && shown.orientation == .portrait)
    }

    @Test func presetsSavedBeforeTheFilterLeaveItUnchecked() throws {
        let saved = Data(#"{"isEnabled":true,"favoritesOnly":true,"firstDay":0,"lastDay":0}"#.utf8)
        let settings = try JSONDecoder().decode(LibraryFilterSettings.self, from: saved)
        #expect(!settings.filtersOrientation && settings.filters().orientation == nil)
    }
}
