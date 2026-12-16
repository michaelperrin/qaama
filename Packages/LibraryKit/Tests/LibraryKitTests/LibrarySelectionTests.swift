import Foundation
@testable import LibraryKit
import Testing

@MainActor
struct LibrarySelectionTests {
    /// Preferences of its own for a test, removed once done.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "LibrarySelectionTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test func theLastLibraryIsReadBackAsItWasLeft() throws {
        try withDefaults { defaults in
            #expect(LastLibrary(defaults: defaults).selection == nil, "nothing before the first launch")
            let folder = UUID(), preset = UUID(), record = UUID()
            let places: [LibrarySelection] = [.map, .photos, .photosAlbum("album/L0/040"), .photosAlbumFolder("folder/L0/020"), .folder(folder), .subfolder(folder, "2026/Lisbonne"),
                                              .filterPreset(preset), .importRecord(record)]
            for place in places {
                LastLibrary(defaults: defaults).selection = place
                #expect(LastLibrary(defaults: defaults).selection == place)
            }
        }
    }

    @Test func aDeviceOrRecentlyDeletedLeavesTheLibraryBeforeInPlace() throws {
        try withDefaults { defaults in
            let last = LastLibrary(defaults: defaults)
            last.selection = .photosAlbum("album")
            last.selection = .device("card")
            #expect(last.selection == .photosAlbum("album"))
            last.selection = .recentlyDeleted
            #expect(last.selection == .photosAlbum("album"))
            last.selection = nil
            #expect(last.selection == .photosAlbum("album"), "nothing selected is no place to open on")
        }
    }

    @Test func thePlaceInTheGridIsKeptForTheLibraryToOpenOn() throws {
        try withDefaults { defaults in
            let last = LastLibrary(defaults: defaults)
            let album = LibrarySelection.photosAlbum("album")
            last.selection = album
            let place = LastLibrary.Place(library: album, assetID: "photo", row: 420, top: 12.5, date: Date(timeIntervalSince1970: 1_700_000_000))
            last.keep(place)
            #expect(LastLibrary(defaults: defaults).place(in: album) == place)
            #expect(last.place(in: .photos) == nil, "another library opens at the top")

            // Recently Deleted is not opened on: where its grid is leaves the album's place alone.
            last.selection = .recentlyDeleted
            last.keep(LastLibrary.Place(library: .recentlyDeleted, assetID: "deleted", row: 3, top: nil, date: nil))
            #expect(last.place(in: album) == place && last.place(in: .recentlyDeleted) == nil)

            // Left on another library without a grid read since: the album's place is not its own.
            last.selection = .photos
            #expect(last.place(in: .photos) == nil)
            last.forgetPlace(in: .photos)
            #expect(last.place(in: album) == place, "only the library's own place is forgotten")
            last.forgetPlace(in: album)
            #expect(last.place(in: album) == nil)
        }
    }

    @Test func theOpenRowsOfTheSidebarAreReadBackAsTheyWereLeft() throws {
        try withDefaults { defaults in
            #expect(SidebarExpansion(defaults: defaults).rows.isEmpty, "everything closed before the first launch")
            SidebarExpansion(defaults: defaults).rows = ["albums", "folder/2026", "folder/2026/Lisbonne"]
            #expect(SidebarExpansion(defaults: defaults).rows == ["albums", "folder/2026", "folder/2026/Lisbonne"])
            SidebarExpansion(defaults: defaults).rows = []
            #expect(SidebarExpansion(defaults: defaults).rows.isEmpty)
        }
    }

    @Test func theCollapsedSectionsOfTheSidebarAreReadBackApartFromTheRows() throws {
        try withDefaults { defaults in
            #expect(SidebarExpansion(defaults: defaults).collapsedSections.isEmpty, "every section open before the first launch")
            SidebarExpansion(defaults: defaults).collapsedSections = ["last-imports"]
            #expect(SidebarExpansion(defaults: defaults).collapsedSections == ["last-imports"])
            #expect(SidebarExpansion(defaults: defaults).rows.isEmpty)
            SidebarExpansion(defaults: defaults).collapsedSections = []
            #expect(SidebarExpansion(defaults: defaults).collapsedSections.isEmpty)
        }
    }

    @Test func whatCanNoLongerBeReadIsNoLibrary() throws {
        try withDefaults { defaults in
            defaults.set(Data("{\"gallery\":{}}".utf8), forKey: LastLibrary.key)
            #expect(LastLibrary(defaults: defaults).selection == nil)
        }
    }

    @Test func aLibraryIsHeldOnceTheCatalogToldSo() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("LibrarySelectionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let catalog = try LibraryCatalog(store: CatalogStore.inMemory(), previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")))
        let photos = base.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)

        // Before the catalog is read, a folder or a preset can't be told from one that is gone.
        #expect(catalog.holds(.folder(UUID())) == nil && catalog.holds(.filterPreset(UUID())) == nil && catalog.holds(.importRecord(UUID())) == nil)
        #expect(catalog.holds(.photos) == true && catalog.holds(.map) == true && catalog.holds(.recentlyDeleted) == true)
        // Nor an album before the albums are listed.
        #expect(catalog.holds(.photosAlbum("missing")) == nil)
        #expect(catalog.holds(.device("card")) == false, "a device is plugged in or it isn't")

        await catalog.load()
        let folder = try await catalog.addFolder(photos)
        let preset = catalog.filterPresets.add(named: "Paris", library: .photos, settings: LibraryFilterSettings(), undoManager: nil)
        #expect(catalog.holds(.folder(folder.id)) == true && catalog.holds(.subfolder(folder.id, "2026")) == true)
        #expect(catalog.holds(.filterPreset(preset.id)) == true)
        #expect(catalog.holds(.folder(UUID())) == false && catalog.holds(.subfolder(UUID(), "2026")) == false)
        #expect(catalog.holds(.filterPreset(UUID())) == false && catalog.holds(.importRecord(UUID())) == false)
    }
}
