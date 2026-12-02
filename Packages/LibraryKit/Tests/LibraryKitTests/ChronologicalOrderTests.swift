import Foundation
@testable import LibraryKit
import Testing

@MainActor
struct ChronologicalOrderTests {
    @Test func theCatalogGivesItsChronologicalOrderToEverySourceItMakes() throws {
        let catalog = try LibraryCatalog(store: CatalogStore.inMemory())
        let album = catalog.photosSource(for: PhotosAlbum(id: "album", title: "Trip", kind: .user, estimatedCount: 0))
        catalog.chronologicalOrder = .oldestFirst
        for source in [catalog.photos, catalog.recentlyDeleted, album] as [any LibrarySource] + [catalog.everywhere, catalog.byDate] {
            #expect(source.query.listsNewestLast)
        }
        #expect(catalog.photosSource(for: PhotosAlbum(id: "other", title: "Home", kind: .user, estimatedCount: 0)).query.listsNewestLast, "made after the change")
        catalog.chronologicalOrder = .newestFirst
        #expect(!catalog.photos.query.ascending && !album.query.ascending)
    }
}
