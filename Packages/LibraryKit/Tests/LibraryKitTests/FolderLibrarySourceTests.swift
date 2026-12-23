import CoreGraphics
import Foundation
import ImageIO
import ImageIOKit
@testable import LibraryKit
import Testing
import UniformTypeIdentifiers

@MainActor
struct FolderLibrarySourceTests {
    private func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderLibrarySourceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.png", "b.png"] {
            let context = CGContext(data: nil, width: 12, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 6))
            let destination = CGImageDestinationCreateWithURL(root.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
        return root
    }

    private func makeSource(root: URL) throws -> FolderLibrarySource {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data(), displayName: "Source")
        let cache = PreviewCache(directory: root.appendingPathComponent(".previews"))
        return FolderLibrarySource(folder: folder, url: root, store: store, previewCache: cache)
    }

    /// Waits for the observation to deliver, up to a second.
    private func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 200 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func loadsAssetsWithStableIdentifiersAndReadsMetadata() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)

        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        #expect(source.assets.count == 2)
        #expect(source.assets.allSatisfy { UUID(uuidString: $0.id) != nil })
        await wait { source.assets.allSatisfy { $0.pixelWidth == 12 } }
        #expect(source.assets.allSatisfy { $0.pixelWidth == 12 && $0.pixelHeight == 6 })
        #expect(source.loadError == nil)
        var names: [String?] = []
        for asset in source.assets {
            await names.append(source.resourceInfo(for: asset).originalFileName)
        }
        #expect(names.allSatisfy { $0?.hasSuffix(".jpg") == true || $0?.hasSuffix(".png") == true || $0?.hasSuffix(".JPG") == true })
    }

    /// As when the app opens on a subdirectory: the scope is set before the first listing, or
    /// right after it was asked for.
    @Test(arguments: [true, false]) func openedOnASubdirectoryItListsOnlyIt(scopedFirst: Bool) async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let trip = root.appendingPathComponent("Trip")
        try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: root.appendingPathComponent("b.png"), to: trip.appendingPathComponent("b.png"))
        let source = try makeSource(root: root)

        if scopedFirst {
            source.query.folderPath = "Trip"
            await source.load()
        } else {
            async let loading: Void = source.load()
            source.query.folderPath = "Trip"
            await loading
        }
        await wait { source.assets.count == 1 && !source.isScanning }
        let asset = try #require(source.assets.first)
        #expect(source.assets.count == 1)
        #expect(await source.resourceInfo(for: asset).originalFileName == "b.png")
        #expect(source.listedFolderPath == "Trip")
        await wait { !source.subfolders.isEmpty }
        #expect(source.subfolders.map(\.path) == ["Trip"])

        // Back to the whole folder: the listing says whose it is once it changed.
        source.query.folderPath = nil
        #expect(source.listedFolderPath == "Trip" && source.assets.count == 1, "the listing left stays until the catalog answers")
        await wait { source.listedFolderPath == nil }
        #expect(source.listedFolderPath == nil && source.assets.count == 2)
    }

    @Test func givesTheFileOfEachPhotoForTheFinder() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 }

        #expect(source.hasFileURLs)
        let urls = source.fileURLs(for: Array(source.assets))
        #expect(Set(urls.map(\.lastPathComponent)) == ["a.png", "b.png"])
        #expect(urls.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL })
        #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        let gone = LibraryAsset(id: UUID().uuidString, pixelWidth: 1, pixelHeight: 1, creationDate: nil, isFavorite: false)
        #expect(source.fileURL(for: gone) == nil)
        // Photos owns its files: the sample source, like it, has none to show.
        let sample = SampleLibrarySource(count: 1)
        #expect(sample.fileURL(for: sample.assets[0]) == nil && !sample.hasFileURLs)
    }

    @Test func detailsNameTheFileAndGiveItsHeaderWhetherIndexedOrNot() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 }

        // Asked as soon as the files are listed: the metadata phase may not have read them yet.
        for asset in source.assets {
            let early = await source.details(for: asset, allowingDownload: false)
            #expect(early.fileName == "a.png" || early.fileName == "b.png")
            #expect(early.metadata?.pixelWidth == 12 && early.metadata?.pixelHeight == 6)
            #expect(!early.isOriginalInCloud)
        }

        await wait { source.assets.allSatisfy { $0.pixelWidth == 12 } && !source.isScanning }
        let names = await Set(source.assets.asyncMap { await source.details(for: $0, allowingDownload: false).fileName })
        #expect(names == ["a.png", "b.png"])
        let indexed = try await source.details(for: #require(source.assets.first), allowingDownload: false)
        #expect(indexed.metadata?.pixelWidth == 12 && indexed.metadata?.pixelHeight == 6)
    }

    @Test func detailsCarryTheLocationWrittenInTheFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderLibrarySourceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let context = try #require(CGContext(data: nil, width: 12, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.fill(CGRect(x: 0, y: 0, width: 12, height: 6))
        let gps: [CFString: Any] = [kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 48.8584, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 2.2945, kCGImagePropertyGPSLongitudeRef: "E",
        ]]
        let destination = try #require(CGImageDestinationCreateWithURL(root.appendingPathComponent("tower.jpg") as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), gps as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 1 && source.assets.allSatisfy { $0.pixelWidth == 12 } && !source.isScanning }
        // Indexed by now: the panel still reads the file itself.
        let details = try await source.details(for: #require(source.assets.first), allowingDownload: false)
        let location = try #require(details.metadata?.location)
        #expect(abs(location.latitude - 48.8584) < 0.0001 && abs(location.longitude - 2.2945) < 0.0001)
    }

    /// A folder of three photos: one taken in Paris, one in Lyon, one nowhere the file knows of.
    private func makePlacedFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderLibrarySourceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let places: [(name: String, place: GeoCoordinate?)] = [
            ("paris.jpg", GeoCoordinate(latitude: 48.8584, longitude: 2.2945)), ("lyon.jpg", GeoCoordinate(latitude: 45.764, longitude: 4.8357)),
            ("nowhere.jpg", nil),
        ]
        for (name, place) in places {
            let context = try #require(CGContext(data: nil, width: 12, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 6))
            let gps: [CFString: Any] = place.map { [kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: $0.latitude, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: $0.longitude, kCGImagePropertyGPSLongitudeRef: "E",
            ]] } ?? [:]
            let destination = try #require(CGImageDestinationCreateWithURL(root.appendingPathComponent(name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            try CGImageDestinationAddImage(destination, #require(context.makeImage()), gps as CFDictionary)
            #expect(CGImageDestinationFinalize(destination))
        }
        return root
    }

    @Test func placesThePhotosWhoseFileHoldsAPosition() async throws {
        let root = try makePlacedFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        #expect(source.hasPlaces)
        await source.load()
        await wait { source.assets.count == 3 && !source.isScanning }

        // Positions come with the headers, read in the background: the version tells the map to load again.
        #expect(source.placesVersion > 0)
        let located = await source.locatedAssets()
        let names = located.compactMap { source.asset(id: $0.id).flatMap { source.fileURL(for: $0)?.lastPathComponent } }
        #expect(names.sorted() == ["lyon.jpg", "paris.jpg"])
        let paris = try #require(located.first { source.asset(id: $0.id).flatMap { source.fileURL(for: $0)?.lastPathComponent } == "paris.jpg" })
        #expect(abs(paris.coordinate.latitude - 48.8584) < 0.0001 && abs(paris.coordinate.longitude - 2.2945) < 0.0001)

        // The map built from them shows two groups once zoomed on France.
        let model = PhotoMapModel()
        await model.load(from: source)
        model.show(region: GeoRegion(south: 41, west: -6, north: 52, east: 9), worldWidth: 20000, spacing: 90)
        await model.waitUntilSettled()
        #expect(model.locatedCount == 2 && model.clusters.count == 2)
        #expect(model.clusters.allSatisfy { model.cover(of: $0) != nil })
    }

    @Test func aGroupPickedOnTheMapNarrowsTheGridAndLeavesTheMapWhole() async throws {
        let root = try makePlacedFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 3 && !source.isScanning }
        let located = await source.locatedAssets()
        let version = source.placesVersion
        let group = try #require(located.first)
        let other = try #require(located.last)

        source.query.onlyAssetIDs = [group.id]
        // Cut out of what the catalog already delivered: no wait.
        #expect(source.assets.map(\.id) == [group.id])
        #expect(source.index(of: group.id) == 0 && source.index(of: other.id) == nil)
        // The map keeps every placed photo, and can still show the thumbnail of one outside the group.
        #expect(await source.locatedAssets() == located)
        #expect(source.placesVersion == version)
        #expect(source.asset(id: other.id) != nil)

        // A decision made in the group stays in the group.
        try await source.setRating(4, for: #require(source.asset(id: group.id)))
        await wait { source.assets.first?.rating == 4 }
        #expect(source.assets.map(\.id) == [group.id] && source.assets.first?.rating == 4)

        source.query.onlyAssetIDs = nil
        #expect(source.assets.count == 3)
        #expect(source.placesVersion == version)
    }

    @Test func tellsWhileAQueryIsBeingApplied() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        #expect(!source.isApplyingQuery)

        // The catalog answers off the main actor: until then the photos shown are the old query's.
        source.query.filters.fileTypes = [.jpeg]
        #expect(source.isApplyingQuery)
        await wait { source.assets.isEmpty }
        #expect(!source.isApplyingQuery)

        // A group of the map is cut out of what the catalog delivered, at once.
        source.query.filters.fileTypes = nil
        await wait { source.assets.count == 2 }
        source.query.onlyAssetIDs = [source.assets[0].id]
        #expect(!source.isApplyingQuery && source.assets.count == 1)
    }

    @Test func theMapFollowsTheFiltersOfTheFolder() async throws {
        let root = try makePlacedFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 3 && !source.isScanning }
        let version = source.placesVersion
        let paris = try #require(source.assets.first { source.fileURL(for: $0)?.lastPathComponent == "paris.jpg" })
        try await source.setRating(5, for: paris)

        source.query.filters.rating = .atLeast(3)
        await wait { source.assets.count == 1 }
        #expect(await source.locatedAssets().map(\.id) == [paris.id])
        #expect(source.placesVersion > version)
    }

    @Test func correctingTheCaptureDateWritesTheSidecarAndLeavesTheImageAlone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderLibrarySourceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = root.appendingPathComponent("clock.jpg")
        let context = try #require(CGContext(data: nil, width: 12, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.fill(CGRect(x: 0, y: 0, width: 12, height: 6))
        let exif: [CFString: Any] = [kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: "2026:10:29 14:03:12", kCGImagePropertyExifOffsetTimeOriginal: "+01:00",
        ]]
        let destination = try #require(CGImageDestinationCreateWithURL(image as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), exif as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let imageBytes = try Data(contentsOf: image)
        let shot = try #require(ISO8601DateFormatter().date(from: "2026-10-29T13:03:12Z"))

        let source = try makeSource(root: root)
        #expect(source.capabilities.contains(.captureDate))
        await source.load()
        await wait { source.assets.count == 1 && source.assets[0].creationDate == shot && !source.isScanning }
        let asset = try #require(source.assets.first)
        #expect(source.captureDate(for: asset) == shot)

        // The camera's clock was an hour late.
        let corrected = shot.addingTimeInterval(3600)
        try await source.setCaptureDate(corrected, for: asset)
        await wait { source.assets.first?.creationDate == corrected }
        #expect(source.assets.first?.creationDate == corrected)
        #expect(source.captureDate(for: asset) == corrected)
        #expect(try Sidecar.read(forImageAt: image)?.captureDate == corrected)
        #expect(try Data(contentsOf: image) == imageBytes, "the original is never rewritten")
        let details = await source.details(for: asset, allowingDownload: false)
        #expect(details.metadata?.captureDate == corrected)

        // A rescan reads the correction back from the sidecar, as after a catalog rebuild.
        source.rescan()
        await wait { !source.isScanning }
        #expect(source.captureDate(for: asset) == corrected)

        // Setting the file's own date again, as an undo does, removes the correction and the sidecar with it.
        try await source.setCaptureDate(shot, for: asset)
        await wait { source.assets.first?.creationDate == shot }
        #expect(source.captureDate(for: asset) == shot)
        #expect(try Sidecar.read(forImageAt: image) == nil)

        try await source.setCaptureDate(corrected, for: asset)
        try await source.setCaptureDate(nil, for: asset)
        #expect(source.captureDate(for: asset) == shot)
        #expect(try Sidecar.read(forImageAt: image) == nil)
    }

    @Test func assigningALocationWritesTheSidecarAndMovesThePhotoOnTheMap() async throws {
        let root = try makePlacedFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        #expect(source.capabilities.contains(.location))
        await source.load()
        await wait { source.assets.count == 3 && !source.isScanning && source.assets.filter { $0.location != nil }.count == 2 }
        func photo(_ name: String) throws -> LibraryAsset {
            try #require(source.assets.first { source.fileURL(for: $0)?.lastPathComponent == name })
        }
        let nowhere = try photo("nowhere.jpg"), paris = try photo("paris.jpg")
        let nowhereFile = try #require(source.fileURL(for: nowhere)), parisFile = try #require(source.fileURL(for: paris))
        let imageBytes = try Data(contentsOf: nowhereFile)
        let fileParis = try #require(source.location(for: paris))

        // A photo the file doesn't place gets a position.
        let etretat = GeoCoordinate(latitude: 49.7073, longitude: 0.2036)
        let version = source.placesVersion
        try await source.setLocation(etretat, for: nowhere)
        await wait { source.placesVersion > version }
        #expect(source.location(for: nowhere) == etretat)
        #expect(source.asset(id: nowhere.id)?.location == etretat)
        #expect(try Sidecar.read(forImageAt: nowhereFile)?.location == .place(etretat))
        #expect(try Data(contentsOf: nowhereFile) == imageBytes, "the original is never rewritten")
        #expect(await source.locatedAssets().contains { $0.id == nowhere.id && $0.coordinate == etretat })
        #expect(await source.details(for: nowhere, allowingDownload: false).metadata?.location == etretat)

        // A photo the file places is moved, and the correction wins over the header.
        let lyon = GeoCoordinate(latitude: 45.764, longitude: 4.8357)
        try await source.setLocation(lyon, for: paris)
        #expect(source.location(for: paris) == lyon)
        #expect(await source.details(for: paris, allowingDownload: false).metadata?.location == lyon)

        // A rescan reads the corrections back from the sidecars, as after a catalog rebuild.
        source.rescan()
        await wait { !source.isScanning }
        #expect(source.location(for: nowhere) == etretat && source.location(for: paris) == lyon)

        #expect(source.originalLocation(for: paris) == OriginalLocation(coordinate: fileParis))
        #expect(source.originalLocation(for: nowhere) == OriginalLocation(coordinate: nil))

        // Putting back the file's own position, as an undo or Revert does, removes the correction and the sidecar with it.
        try await source.setLocation(fileParis, for: paris)
        #expect(source.location(for: paris) == fileParis)
        #expect(source.originalLocation(for: paris) == nil, "nothing to go back to")
        #expect(try Sidecar.read(forImageAt: parisFile) == nil)
        try await source.setLocation(nil, for: nowhere)
        #expect(source.location(for: nowhere) == nil)
        #expect(try Sidecar.read(forImageAt: nowhereFile) == nil)

        // A photo whose file places it can be said to have no location: it leaves the map.
        try await source.setLocation(nil, for: paris)
        await wait { source.asset(id: paris.id)?.location == nil }
        #expect(source.location(for: paris) == nil)
        #expect(try Sidecar.read(forImageAt: parisFile)?.location == .removed)
        #expect(await source.details(for: paris, allowingDownload: false).metadata?.location == nil)
        #expect(await !source.locatedAssets().contains { $0.id == paris.id })
        source.rescan()
        await wait { !source.isScanning }
        #expect(source.location(for: paris) == nil, "read back from the sidecar")
        try await source.setLocation(fileParis, for: paris)
        #expect(source.location(for: paris) == fileParis && source.originalLocation(for: paris) == nil)
    }

    @Test func timelineGroupsThePhotosByMonthAndFollowsACorrectedDate() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }

        // The generated images carry no capture date: one section, without a month.
        #expect(source.timeline?.sections.map(\.range) == [0 ..< 2])
        #expect(source.timeline?.sections.first?.month == nil)
        #expect(source.timeline?.isComplete == true)

        // Dated photos come first, in their month; those without a date stay last.
        let asset = try #require(source.assets.first)
        let shot = try #require(Calendar.current.date(from: DateComponents(year: 2017, month: 5, day: 14, hour: 12)))
        try await source.setCaptureDate(shot, for: asset)
        await wait { source.timeline?.sections.count == 2 }
        #expect(source.timeline?.sections.map(\.month) == [YearMonth(year: 2017, month: 5), nil])
        #expect(source.timeline?.sections.map(\.range) == [0 ..< 1, 1 ..< 2])
        #expect(source.assets.first?.id == asset.id)

        // Months are places in the grid only when it is sorted by capture date.
        source.query.sort = .fileName
        await wait { source.timeline == nil }
        #expect(source.timeline == nil)
        source.query.sort = .captureDate
        await wait { source.timeline != nil }
        #expect(source.timeline?.sections.count == 2)
    }

    @Test func findsThePlaceOfAPhotoAndOrdersASelectionLikeTheListing() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let listed = source.assets.map(\.id)
        #expect(source.index(of: listed[0]) == 0 && source.index(of: listed[1]) == 1)
        #expect(source.index(of: "not-a-uuid") == nil && source.index(of: UUID().uuidString) == nil)
        #expect(source.assets(withIDs: Set(listed)).map(\.id) == listed)
        // The listing turned around: the places follow.
        source.query.sort = .fileName
        source.query.ascending = false
        await wait { source.assets.map(\.id) == Array(listed.reversed()) || source.assets.map(\.id) == listed }
        let now = source.assets.map(\.id)
        #expect(now.enumerated().allSatisfy { source.index(of: $0.element) == $0.offset })
        #expect(source.assets(withIDs: Set(listed)).map(\.id) == now)
    }

    @Test func detailsOfAnUnknownPhotoFallBackToTheListing() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        let stranger = LibraryAsset(id: UUID().uuidString, pixelWidth: 30, pixelHeight: 20, creationDate: nil, isFavorite: false)
        let details = await source.details(for: stranger, allowingDownload: false)
        #expect(details == AssetDetails(stranger))
        #expect(details.fileName == nil && details.metadata?.pixelWidth == 30)
    }

    @Test func ratingWritesTheSidecarAndTheCatalog() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let asset = try #require(source.assets.first)

        try await source.setRating(4, for: asset)
        await wait { source.assets.first { $0.id == asset.id }?.rating == 4 }
        #expect(source.assets.first { $0.id == asset.id }?.rating == 4)

        let image = root.appendingPathComponent(asset.id == source.assets[0].id ? "a.png" : "b.png")
        let sidecars = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".qaama") }
        #expect(sidecars.count == 1)
        let sidecar = try #require(try Sidecar.read(forImageAt: root.appendingPathComponent(String(sidecars[0].dropLast(6)))))
        #expect(sidecar.rating == 4 && sidecar.id.uuidString == asset.id)
        _ = image

        // Back to zero: the sidecar disappears, the catalog follows.
        try await source.setRating(0, for: asset)
        await wait { source.assets.first { $0.id == asset.id }?.rating == 0 }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".qaama") }.isEmpty)
    }

    /// Changes to one photo close together all reach the sidecar and the catalog, whichever finishes
    /// reading the sidecar first.
    @Test func changesCloseTogetherAreAllKept() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let asset = try #require(source.assets.first)

        async let rating: Void = source.setRating(4, for: asset)
        async let flag: Void = source.setFlag(.picked, for: asset)
        async let keywords: Void = source.setKeywords(["lapland"], for: asset)
        _ = try await (rating, flag, keywords)

        let image = try #require(source.fileURL(for: asset))
        let sidecar = try #require(try Sidecar.read(forImageAt: image))
        #expect(sidecar.rating == 4 && sidecar.flag == .picked && sidecar.keywords == ["lapland"])
        await wait { source.asset(id: asset.id)?.keywords == ["lapland"] }
        let listed = try #require(source.asset(id: asset.id))
        #expect(listed.rating == 4 && listed.flag == .picked && listed.keywords == ["lapland"])
    }

    @Test func manyChangesAreWrittenAtOnceAndBuildOnEachOther() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let (first, second) = (source.assets[0], source.assets[1])
        let gone = LibraryAsset(id: UUID().uuidString, pixelWidth: 1, pixelHeight: 1, creationDate: nil, isFavorite: false)

        let failures = await source.write([
            AssetChangeRequest(asset: first, change: .rating(5)),
            AssetChangeRequest(asset: gone, change: .rating(2)),
            AssetChangeRequest(asset: second, change: .flag(.rejected)),
            AssetChangeRequest(asset: first, change: .keywords(["aurora"])),
        ])

        #expect(Set(failures.keys) == [1])
        for asset in [first, second] {
            let image = try #require(source.fileURL(for: asset))
            let sidecar = try #require(try Sidecar.read(forImageAt: image))
            #expect(asset.id == first.id
                ? sidecar.rating == 5 && sidecar.keywords == ["aurora"]
                : sidecar.flag == .rejected)
        }
        await wait { source.asset(id: first.id)?.keywords == ["aurora"] && source.asset(id: second.id)?.flag == .rejected }
        let listed = try #require(source.asset(id: first.id))
        #expect(listed.rating == 5 && listed.keywords == ["aurora"])
        #expect(source.asset(id: second.id)?.flag == .rejected)
    }

    @Test func flagsAndKeywordsRoundTripThroughTheSidecar() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let asset = try #require(source.assets.first)
        #expect(source.capabilities == [.favorite, .rating, .flag, .keywords, .captureDate, .location, .originalLocation, .deletion, .duplication, .conversion, .moving, .adding, .editing])

        try await source.setFlag(.rejected, for: asset)
        try await source.setKeywords([" lapland", "", "winter "], for: asset)
        await wait { source.assets.first { $0.id == asset.id }?.keywords == ["lapland", "winter"] }
        let updated = try #require(source.assets.first { $0.id == asset.id })
        #expect(updated.flag == .rejected && updated.keywords == ["lapland", "winter"])
        #expect(await source.keywords(for: updated) == ["lapland", "winter"])

        let sidecarName = try #require(try FileManager.default.contentsOfDirectory(atPath: root.path).first { $0.hasSuffix(".qaama") })
        let sidecar = try #require(try Sidecar.read(forImageAt: root.appendingPathComponent(String(sidecarName.dropLast(6)))))
        #expect(sidecar.flag == .rejected && sidecar.keywords == ["lapland", "winter"])
    }

    /// A folder's favorite lives in the sidecar, as Photos' lives in its library, and filters the folder.
    @Test func aFavoriteGoesIntoTheSidecarAndFiltersTheFolder() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        #expect(source.queryCapabilities.contains(.favorite))
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let asset = try #require(source.assets.first)
        let image = try #require(source.fileURL(for: asset))

        try await source.setFavorite(true, for: asset)
        await wait { source.asset(id: asset.id)?.isFavorite == true }
        #expect(try Sidecar.read(forImageAt: image)?.isFavorite == true)
        source.query.filters.favoritesOnly = true
        await wait { source.assets.count == 1 }
        #expect(source.assets.map(\.id) == [asset.id])

        // Nothing else to keep: the sidecar goes.
        try await source.setFavorite(false, for: asset)
        await wait { source.assets.isEmpty }
        #expect(try Sidecar.read(forImageAt: image) == nil)
    }

    @Test func savingAnEditMarksTheAssetAndKeepsTheRating() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let asset = try #require(source.assets.first)
        try await source.setRating(3, for: asset)

        let jpeg = try #require(CGImageSourceCreateWithURL(root.appendingPathComponent("a.png") as CFURL, nil)).makeJPEG()
        try await source.saveEdit(EditingOutput(recipeData: Data(#"{"exposure":1}"#.utf8), renderedJPEG: jpeg), for: asset)
        await wait { source.assets.first { $0.id == asset.id }?.hasEdit == true }
        let edited = try #require(source.assets.first { $0.id == asset.id })
        #expect(edited.hasEdit && edited.rating == 3)
        #expect(try await source.editingInput(for: edited).recipeData != nil)

        try await source.saveEdit(EditingOutput(recipeData: Data(), renderedJPEG: Data(), isReset: true), for: edited)
        await wait { source.assets.first { $0.id == asset.id }?.hasEdit == false }
        let reset = try #require(source.assets.first { $0.id == asset.id })
        #expect(!reset.hasEdit && reset.rating == 3)
    }

    /// A rating or a flag rewrites the sidecar, not the edit: the thumbnail keeps coming from the
    /// preview already rendered. A new recipe is a new preview.
    @Test func decidingOnAnEditedPhotoKeepsItsPreview() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        await source.load()
        await wait { source.assets.count == 2 && !source.isScanning }
        let asset = try #require(source.assets.first)
        let jpeg = try #require(CGImageSourceCreateWithURL(root.appendingPathComponent("a.png") as CFURL, nil)).makeJPEG()
        let renders = RenderCount()
        source.previewRenderer = { _, _ in
            await renders.add()
            return jpeg
        }
        let previews = root.appendingPathComponent(".previews")
        func previewFiles() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: previews.path)
        }

        try await source.saveEdit(EditingOutput(recipeData: Data(#"{"exposure":1}"#.utf8), renderedJPEG: jpeg), for: asset)
        let stored = try previewFiles()
        #expect(stored.count == 1)

        // Into the next second, so the sidecar written by the rating has another date to the second
        // (what a key made of its date would see).
        let fraction = Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        try await Task.sleep(for: .seconds(1.05 - fraction))
        try await source.setRating(4, for: asset)
        try await source.setFlag(.picked, for: asset)
        let decided = try #require(source.asset(id: asset.id))
        #expect(decided.hasEdit && decided.rating == 4)
        #expect(await source.thumbnail(for: decided, pixelSize: CGSize(width: 64, height: 64), fit: .fit) != nil)
        #expect(await renders.count == 0)
        #expect(try previewFiles() == stored)

        try await source.saveEdit(EditingOutput(recipeData: Data(#"{"exposure":2}"#.utf8), renderedJPEG: jpeg), for: decided)
        let replaced = try previewFiles()
        #expect(replaced.count == 1 && replaced != stored)
    }
}

/// How many times a test's preview renderer was called.
private actor RenderCount {
    private(set) var count = 0

    func add() {
        count += 1
    }
}

@MainActor
private extension AssetCollection {
    /// `map` with an asynchronous transform, in order.
    func asyncMap<T>(_ transform: (LibraryAsset) async -> T) async -> [T] {
        var results: [T] = []
        for asset in self {
            await results.append(transform(asset))
        }
        return results
    }
}

private extension CGImageSource {
    func makeJPEG() -> Data {
        let image = CGImageSourceCreateImageAtIndex(self, 0, nil)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
