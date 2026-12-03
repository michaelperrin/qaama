import Foundation
@testable import LibraryKit
import Testing

struct FileTypeAndCameraFilterTests {
    // MARK: - Kinds of file

    @Test func variantsOfAFormatAreOneKind() {
        #expect(PhotoFileType.kinds(of: "public.jpeg", isRAW: false) == [.jpeg])
        #expect(PhotoFileType.kinds(of: "public.heic", isRAW: false) == [.heif])
        #expect(PhotoFileType.kinds(of: "public.heif", isRAW: false) == [.heif])
        #expect(PhotoFileType.kinds(of: "com.fuji.raw-image", isRAW: true) == [.raw])
        #expect(PhotoFileType.kinds(of: "org.webmproject.webp", isRAW: false) == [.other])
        // A Photos asset holding a RAW and a JPEG has the JPEG's type and is both.
        #expect(PhotoFileType.kinds(of: "public.jpeg", isRAW: true) == [.raw, .jpeg])
    }

    // MARK: - Folders

    private func makeFolder() async throws -> (CatalogStore, CatalogFolder) {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data(), displayName: "Trip")
        try await store.save(folder)
        return (store, folder)
    }

    private func item(_ folder: CatalogFolder, _ path: String, _ type: String, isRAW: Bool = false) -> CatalogItem {
        CatalogItem(folderID: folder.id, relativePath: path, fileType: type, fileSize: 1, contentModified: Date(timeIntervalSince1970: 10), isRAW: isRAW)
    }

    private func names(_ store: CatalogStore, _ folder: CatalogFolder, _ query: LibraryQuery) async throws -> Set<String> {
        try await Set(store.items(inFolder: folder.id, query: query).map(\.fileName))
    }

    @Test func aFolderListsTheKindsAsked() async throws {
        let (store, folder) = try await makeFolder()
        var raw = item(folder, "DSCF0001.RAF", "com.fuji.raw-image", isRAW: true)
        var twin = item(folder, "DSCF0001.JPG", "public.jpeg")
        raw.pairedItemID = twin.id
        twin.pairedItemID = raw.id
        try await store.save([raw, twin, item(folder, "alone.jpg", "public.jpeg"), item(folder, "phone.heic", "public.heic"),
                              item(folder, "screen.png", "public.png"), item(folder, "anim.gif", "com.compuserve.gif")])

        var query = LibraryQuery()
        query.filters.fileTypes = [.raw]
        #expect(try await names(store, folder, query) == ["DSCF0001.RAF"])
        // The pair shows as its RAW, which stands for its JPEG too.
        query.filters.fileTypes = [.jpeg]
        #expect(try await names(store, folder, query) == ["DSCF0001.RAF", "alone.jpg"])
        query.includesPairedJPEGs = true
        #expect(try await names(store, folder, query) == ["DSCF0001.JPG", "alone.jpg"])
        query.includesPairedJPEGs = false

        query.filters.fileTypes = [.heif, .png]
        #expect(try await names(store, folder, query) == ["phone.heic", "screen.png"])
        query.filters.fileTypes = [.other]
        #expect(try await names(store, folder, query) == ["anim.gif"])
        query.filters.fileTypes = []
        #expect(try await names(store, folder, query).isEmpty)
    }

    @Test func aFolderListsTheCameraSettingsAsked() async throws {
        let (store, folder) = try await makeFolder()
        var fuji = item(folder, "fuji.jpg", "public.jpeg")
        fuji.cameraModel = "X-T30"; fuji.lens = "XF18mmF2 R"; fuji.aperture = 5.6; fuji.exposureTime = 1.0 / 2000; fuji.iso = 500
        var phone = item(folder, "phone.heic", "public.heic")
        phone.cameraModel = "iPhone 12"; phone.lens = "iPhone 12 back camera"; phone.aperture = 1.6; phone.exposureTime = 1.0 / 121; phone.iso = 50
        // A scan: its header says nothing.
        let scan = item(folder, "scan.png", "public.png")
        try await store.save([fuji, phone, scan])

        var query = LibraryQuery()
        query.filters.cameras = ["X-T30"]
        #expect(try await names(store, folder, query) == ["fuji.jpg"])
        query = LibraryQuery()
        query.filters.lenses = ["iPhone 12 back camera", "gone"]
        #expect(try await names(store, folder, query) == ["phone.heic"])

        query = LibraryQuery()
        // f/1.4 to f/2 takes the phone's f/1.6; f/1 and beyond is open-ended.
        query.filters.aperture = ExposureScale.aperture.accepted(1.4 ... 2)
        #expect(try await names(store, folder, query) == ["phone.heic"])
        query.filters.aperture = ExposureScale.aperture.accepted(1 ... 32)
        #expect(try await names(store, folder, query) == ["fuji.jpg", "phone.heic"], "a photo that doesn't say isn't listed")
        query = LibraryQuery()
        // 1/121 s is within 1/125 to 1/60 s.
        query.filters.shutterSpeed = ExposureScale.shutterSpeed.accepted(1.0 / 125 ... 1.0 / 60)
        #expect(try await names(store, folder, query) == ["phone.heic"])
        query = LibraryQuery()
        query.filters.iso = ExposureScale.iso.accepted(400 ... 51200)
        #expect(try await names(store, folder, query) == ["fuji.jpg"])

        let choices = try await store.cameraChoices(inFolder: folder.id)
        #expect(choices.cameras == ["iPhone 12", "X-T30"])
        #expect(choices.lenses == ["iPhone 12 back camera", "XF18mmF2 R"])
    }

    // MARK: - Photos index

    @Test func thePhotosIndexFindsTheKindsAsked() async throws {
        let store = try PhotosIndexStore(catalog: CatalogStore.inMemory())
        let second = Date(timeIntervalSince1970: 100)
        try await store.save([
            // A pair held as two assets, and one held as one.
            PhotosAssetEntry(id: "raw", fileName: "DSCF0001.RAF", captureDate: second, isRAW: true, fileType: "com.fuji.raw-image"),
            PhotosAssetEntry(id: "twin", fileName: "DSCF0001.JPG", captureDate: second, isRAW: false, fileType: "public.jpeg"),
            PhotosAssetEntry(id: "both", fileName: "DSCF0002.JPG", captureDate: second, isRAW: true, fileType: "public.jpeg"),
            PhotosAssetEntry(id: "phone", fileName: "IMG_0001.HEIC", captureDate: second, isRAW: false, fileType: "public.heic"),
        ])

        #expect(try await Set(store.search("", fileTypes: [.raw]) ?? []) == ["raw", "both"])
        #expect(try await Set(store.search("", fileTypes: [.jpeg]) ?? []) == ["raw", "twin", "both"])
        #expect(try await Set(store.search("", fileTypes: [.jpeg], pairsShowAsOne: false) ?? []) == ["twin", "both"])
        #expect(try await Set(store.search("", fileTypes: [.heif]) ?? []) == ["phone"])
        #expect(try await store.search("img", fileTypes: [.raw]) == [])
        #expect(try await store.search("") == nil)
    }

    // MARK: - Panel settings

    @Test func theRAWBoxOfOldPresetsIsTheFileTypeBox() throws {
        let saved = Data(#"{"isEnabled":true,"rawOnly":true,"favoritesOnly":false,"firstDay":0,"lastDay":0}"#.utf8)
        let settings = try JSONDecoder().decode(LibraryFilterSettings.self, from: saved)
        #expect(settings.filtersFileTypes && settings.fileTypes == [.raw])
        #expect(!settings.filtersCameras && settings.aperture == ExposureScale.aperture.full)
    }

    @Test func settingsSurviveAPresetAndTheQuery() throws {
        var settings = LibraryFilterSettings()
        settings.filtersFileTypes = true
        settings.fileTypes = [.jpeg, .heif]
        settings.filtersCameras = true
        settings.cameras = ["X-T30"]
        settings.filtersAperture = true
        settings.aperture = 2 ... 8
        settings.filtersShutterSpeed = true
        settings.shutterSpeed = 1.0 / 8000 ... 1.0 / 125
        settings.filtersISO = true
        settings.iso = 800 ... 51200

        let decoded = try JSONDecoder().decode(LibraryFilterSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)

        let filters = settings.filters()
        #expect(filters.fileTypes == [.jpeg, .heif] && filters.cameras == ["X-T30"] && filters.lenses == nil)
        #expect(filters.shutterSpeed?.lowerBound == 0 && filters.iso?.upperBound == .infinity)
        let shown = LibraryFilterSettings(showing: filters)
        #expect(shown.fileTypes == settings.fileTypes && shown.aperture == settings.aperture)
        #expect(shown.shutterSpeed == settings.shutterSpeed && shown.iso == settings.iso)

        // Nothing chosen asks nothing.
        settings.cameras = []
        settings.fileTypes = []
        #expect(settings.filters().cameras == nil && settings.filters().fileTypes == nil)
    }
}
