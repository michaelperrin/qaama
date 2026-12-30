import Foundation
@testable import LibraryKit
import Testing

/// The app used without the Apple Photos library: for folders alone.
@MainActor
struct WithoutPhotosTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "WithoutPhotosTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func onlyAFirstLaunchIsAskedWhereThePhotosAre() throws {
        try withDefaults { defaults in
            #expect(PhotosUse.resolve(in: defaults) == .undecided)
            // Looking at the map without answering is no answer.
            LastLibrary(defaults: defaults).selection = .map
            #expect(PhotosUse.resolve(in: defaults) == .undecided)
            defaults.set(PhotosUse.off.rawValue, forKey: PhotosUse.key)
            #expect(PhotosUse.resolve(in: defaults) == .off)
        }
        try withDefaults { defaults in
            LastLibrary(defaults: defaults).selection = .photos
            #expect(PhotosUse.resolve(in: defaults) == .on, "someone who used the app before the choice existed")
        }
    }

    @Test func whatShowsPhotosGoesAndComesBackWithIt() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("WithoutPhotosTests-\(UUID().uuidString)")
        let directory = base.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let catalog = try LibraryCatalog(store: CatalogStore.inMemory(), previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")))
        catalog.usesPhotos = false
        #expect(catalog.holds(.photos) == nil, "told once the folders, shown instead, are known")
        await catalog.load()
        #expect(catalog.holds(.photos) == false && catalog.holds(.photosAlbum("album")) == false && catalog.holds(.recentlyDeleted) == false)
        #expect(catalog.holds(.map) == true && catalog.home() == nil)

        let folder = try await catalog.addFolder(directory)
        #expect(catalog.home() == .allFiles && catalog.home(without: folder) == nil)
        for combined in [catalog.everywhere, catalog.byDate, catalog.byKeyword] {
            #expect(combined.members.count == 1 && !combined.members.contains { $0 is PhotosLibrarySource })
        }
        let ofPhotos = catalog.filterPresets.add(named: "Paris", library: .photos, settings: LibraryFilterSettings(), undoManager: nil)
        let ofFolder = catalog.filterPresets.add(named: "Best", library: .folder(id: folder.id, path: nil), settings: LibraryFilterSettings(), undoManager: nil)
        #expect(catalog.shownPresets.map(\.id) == [ofFolder.id])
        #expect(catalog.holds(.filterPreset(ofPhotos.id)) == false && catalog.holds(.filterPreset(ofFolder.id)) == true)

        catalog.usesPhotos = true
        #expect(catalog.holds(.photos) == true && catalog.home() == .photos && catalog.shownPresets.count == 2)
        #expect(catalog.everywhere.members.count == 2 && catalog.byDate.members.count == 2 && catalog.byKeyword.members.count == 2)
    }

    @Test func datesAndKeywordsLeaveThePhotosIndexOut() async throws {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data(), displayName: "Trips")
        try await store.save(folder)
        var item = CatalogItem(folderID: folder.id, relativePath: "a.jpg", fileType: "public.jpeg", fileSize: 1, contentModified: .now, isRAW: false)
        item.captureDate = Date(timeIntervalSince1970: 1_340_000_000) // June 2012
        item.keywords = ["Lisbon"]
        try await store.save([item])
        let entry = PhotosAssetEntry(id: "p", fileName: "IMG.HEIC", captureDate: Date(timeIntervalSince1970: 1_590_000_000), isRAW: false) // May 2020
        try await PhotosIndexStore(catalog: store).save([entry], keywords: ["p": ["Paris"]])

        let catalog = LibraryCatalog(store: store)
        catalog.captureYears.start()
        catalog.keywords.start()
        await waitUntil { catalog.captureYears.isLoaded && catalog.keywords.isLoaded }
        #expect(catalog.captureYears.years.map(\.year) == [2020, 2012] && catalog.keywords.keywords == ["Lisbon", "Paris"])

        catalog.usesPhotos = false
        await waitUntil { catalog.captureYears.years.count == 1 && catalog.keywords.keywords.count == 1 }
        #expect(catalog.captureYears.years.map(\.year) == [2012] && catalog.keywords.keywords == ["Lisbon"])
        #expect(await catalog.knownKeywords() == ["Lisbon"])

        catalog.usesPhotos = true
        await waitUntil { catalog.captureYears.years.count == 2 && catalog.keywords.keywords.count == 2 }
        #expect(catalog.captureYears.years.count == 2 && catalog.keywords.keywords.count == 2, "the index was kept")
    }

    @Test func theIndexStopsAndGoesOnFromWhatItRead() async throws {
        let library = FakePhotosLibrary([FakePhotosLibrary.reading("jpeg", "DSCF0001.JPG", at: 100)])
        let index = try PhotosIndex(store: PhotosIndexStore(catalog: CatalogStore.inMemory()), library: library, settleDelay: .milliseconds(10))
        await index.start()
        await index.waitUntilIdle()
        index.stop()
        await library.add(FakePhotosLibrary.reading("raw", "DSCF0001.RAF", at: 100), isRAW: true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(index.snapshot == PhotosIndexSnapshot(), "nothing is read while it is stopped")

        await index.start()
        await index.waitUntilIdle()
        #expect(index.snapshot.twinIDs == ["jpeg"], "found once started again")
    }
}
