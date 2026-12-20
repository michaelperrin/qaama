import Foundation
@testable import LibraryKit
import Testing

struct PixelSizeFilterTests {
    /// A landscape photo of 24 MP, a portrait one of 12 MP, a small screenshot, and one whose size isn't
    /// read yet.
    private let sizes: [(name: String, width: Int?, height: Int?)] = [
        ("camera", 6000, 4000), ("phone", 3024, 4032), ("screen", 1200, 800), ("unread", nil, nil),
    ]

    private let filters: [(PixelSizeFilter, Set<String>)] = [
        (PixelSizeFilter(.longEdge, .atLeast, 4032), ["camera", "phone"]),
        (PixelSizeFilter(.longEdge, .atMost, 4032), ["phone", "screen"]),
        (PixelSizeFilter(.shortEdge, .atLeast, 3024), ["camera", "phone"]),
        (PixelSizeFilter(.shortEdge, .atMost, 3024), ["phone", "screen"]),
        (PixelSizeFilter(.shortEdge, .atLeast, 3500), ["camera"]),
        (PixelSizeFilter(.megapixels, .atLeast, 12), ["camera", "phone"]),
        (PixelSizeFilter(.megapixels, .atMost, 12.2), ["phone", "screen"]),
        (PixelSizeFilter(.megapixels, .atMost, 1), ["screen"]),
    ]

    @Test func inMemory() {
        for (filter, expected) in filters {
            let found = sizes.filter { filter.matches(width: $0.width ?? 0, height: $0.height ?? 0) }.map(\.name)
            #expect(Set(found) == expected, "\(filter)")
        }
    }

    @Test func aFolderListsTheSizesAsked() async throws {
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
        for (filter, expected) in filters {
            var query = LibraryQuery()
            query.filters.pixelSize = filter
            let names = try await Set(store.items(inFolder: folder.id, query: query).map { ($0.fileName as NSString).deletingPathExtension })
            #expect(names == expected, "\(filter)")
        }
    }

    @Test func thePhotosPredicateListsTheSizesAsked() throws {
        let library: [NSDictionary] = sizes.map { size in
            ["localIdentifier": size.name, "mediaType": 1, "pixelWidth": size.width ?? 0, "pixelHeight": size.height ?? 0]
        }
        for (filter, expected) in filters {
            var query = LibraryQuery()
            query.filters.pixelSize = filter
            let predicate = try #require(PhotosFetchPredicate.make(query: query, native: [.pixelSize, .megapixels], index: nil))
            let found = library.filter { predicate.evaluate(with: $0) }.compactMap { $0["localIdentifier"] as? String }
            #expect(Set(found) == expected, "\(filter)")
        }
        // Where PhotoKit refuses the product of the edges, the filter isn't asked of it.
        var query = LibraryQuery()
        query.filters.pixelSize = PixelSizeFilter(.megapixels, .atLeast, 12)
        let predicate = try #require(PhotosFetchPredicate.make(query: query, native: [.pixelSize], index: nil))
        #expect(!predicate.predicateFormat.contains("pixelWidth"))
    }

    @Test func settingsKeepAValuePerMeasure() throws {
        var settings = LibraryFilterSettings()
        #expect(settings.filters().pixelSize == nil)
        settings.filtersPixelSize = true
        #expect(settings.filters().pixelSize == PixelSizeFilter(.longEdge, .atLeast, 2000))
        settings.pixelSizeMeasure = .megapixels
        settings.pixelSizeComparison = .atMost
        settings.megapixels = 2
        #expect(settings.filters().pixelSize == PixelSizeFilter(.megapixels, .atMost, 2))
        #expect(settings.hasChoices)
        // A value typed beyond what the panel takes is brought back within it.
        settings.megapixels = 0
        #expect(settings.filters().pixelSize?.value == LibraryFilterSettings.megapixelsRange.lowerBound)
        settings.megapixels = 2

        let decoded = try JSONDecoder().decode(LibraryFilterSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
        let shown = LibraryFilterSettings(showing: settings.filters())
        #expect(shown.filtersPixelSize && shown.pixelSizeMeasure == .megapixels && shown.megapixels == 2 && shown.edgeLength == 2000)
    }

    @Test func presetsSavedBeforeTheFilterLeaveItUnchecked() throws {
        let saved = Data(#"{"isEnabled":true,"favoritesOnly":true,"firstDay":0,"lastDay":0}"#.utf8)
        let settings = try JSONDecoder().decode(LibraryFilterSettings.self, from: saved)
        #expect(!settings.filtersPixelSize && settings.filters().pixelSize == nil)
    }
}
