import CoreGraphics
import Foundation
import ImageIOKit
import Observation

/// An in-memory source with generated images, for SwiftUI previews and tests. Stores decisions and
/// edits in memory; supports every capability so every control can be previewed.
@Observable
public final class SampleLibrarySource: LibrarySource {
    public let displayName: String
    public private(set) var assets: AssetCollection = .empty
    public private(set) var timeline: DateTimeline?
    public private(set) var videoCount = 0
    public var capabilities: Set<LibraryCapability> = [.favorite, .rating, .flag, .keywords, .captureDate, .location, .originalLocation, .deletion, .duplication, .editing]
    public var queryCapabilities: Set<QueryCapability> {
        [.sortByRating, .sortByFileName, .rating, .flag, .edited, .favorite, .captureDates, .place, .pixelSize, .megapixels, .orientation, .mediaKind, .search]
    }

    public var query = LibraryQuery.default {
        didSet { refresh() }
    }

    public var hasPlaces: Bool {
        true
    }

    public private(set) var placesVersion = 0

    public func locatedAssets() async -> [LocatedAsset] {
        var listing = query
        listing.onlyAssetIDs = nil
        return byID.values.filter { listing.matches($0) }.compactMap { asset in
            asset.location.map { LocatedAsset(id: asset.id, coordinate: $0, captureDate: asset.creationDate) }
        }
    }

    /// Every other photo was "taken" somewhere, in one of a few French cities in turn: previews show
    /// the Info panel with and without a map, and the map of the library with several groups.
    static func location(of id: LibraryAsset.ID) -> GeoCoordinate? {
        guard let number = id.split(separator: "-").last.flatMap({ Int($0) }), number.isMultiple(of: 2) else { return nil }
        return places[(number / 2) % places.count]
    }

    private static let places = [
        GeoCoordinate(latitude: 48.8584, longitude: 2.2945), GeoCoordinate(latitude: 45.7640, longitude: 4.8357),
        GeoCoordinate(latitude: 43.2965, longitude: 5.3698), GeoCoordinate(latitude: 44.8378, longitude: -0.5792),
        GeoCoordinate(latitude: 48.3904, longitude: -4.4861),
    ]

    private var byID: [String: LibraryAsset] = [:]
    private var images: [String: CGImage] = [:]
    private var recipes: [String: Data] = [:]
    private var snapshots: [String: Data] = [:]
    /// The dates the photos were "shot" at, to go back to when a correction is removed.
    private var ownDates: [String: Date] = [:]

    /// `pairsFirstTwo` makes the first two photos a RAW + JPEG pair stored as two photos. The photos
    /// are "shot" `daysApart` from one another, the first one being the newest: a day by default, more
    /// to spread them over several months. Identifiers are `idPrefix` and a number: two sources shown
    /// as one library need different ones.
    public init(displayName: String = "Sample", count: Int = 12, pairsFirstTwo: Bool = false, daysApart: Double = 1, idPrefix: String = "sample") {
        self.displayName = displayName
        var list: [LibraryAsset] = []
        for index in 0 ..< count {
            let id = "\(idPrefix)-\(index)"
            let landscape = index % 3 != 0
            let size = landscape ? (width: 600, height: 400) : (width: 400, height: 600)
            var asset = LibraryAsset(
                id: id, pixelWidth: size.width, pixelHeight: size.height,
                creationDate: Date(timeIntervalSince1970: 1_700_000_000 - Double(index) * daysApart * 86400),
                isFavorite: index % 5 == 0, rating: index % 6,
                flag: index % 7 == 0 ? .picked : (index % 7 == 1 ? .rejected : .none),
                keywords: index % 2 == 0 ? ["sample", "even"] : [],
                modificationDate: .now, hasEdit: index % 4 == 0, isRAW: pairsFirstTwo && index == 0,
                pairedAssetID: pairsFirstTwo && index < 2 && count >= 2 ? "\(idPrefix)-\(1 - index)" : nil,
                location: Self.location(of: id)
            )
            asset.rating = index % 6
            list.append(asset)
            byID[id] = asset
            ownDates[id] = asset.creationDate
            images[id] = Self.makeImage(width: size.width, height: size.height, hue: Double(index) / Double(max(count, 1)))
        }
        refresh()
    }

    public func asset(id: LibraryAsset.ID) -> LibraryAsset? {
        byID[id]
    }

    public func load() async {}

    public func thumbnail(for asset: LibraryAsset, pixelSize _: CGSize, fit _: ThumbnailFit) async -> CGImage? {
        images[asset.id]
    }

    public func fullSizeImage(for asset: LibraryAsset) async -> CGImage? {
        images[asset.id]
    }

    public func setFavorite(_ isFavorite: Bool, for asset: LibraryAsset) async throws {
        update(asset.id) { $0.isFavorite = isFavorite }
    }

    public func setRating(_ rating: Int, for asset: LibraryAsset) async throws {
        update(asset.id) { $0.rating = rating }
    }

    public func setFlag(_ flag: ItemFlag, for asset: LibraryAsset) async throws {
        update(asset.id) { $0.flag = flag }
    }

    public func setKeywords(_ keywords: [String], for asset: LibraryAsset) async throws {
        update(asset.id) { $0.keywords = keywords }
    }

    public func captureDate(for asset: LibraryAsset) -> Date? {
        byID[asset.id]?.creationDate
    }

    public func setCaptureDate(_ date: Date?, for asset: LibraryAsset) async throws {
        guard capabilities.contains(.captureDate) else { throw LibrarySourceError.unsupported(.captureDate) }
        let own = ownDates[asset.id]
        update(asset.id) { $0.creationDate = date ?? own }
    }

    public func setLocation(_ location: GeoCoordinate?, for asset: LibraryAsset) async throws {
        guard capabilities.contains(.location) else { throw LibrarySourceError.unsupported(.location) }
        update(asset.id) { $0.location = location }
    }

    /// The made-up place of each photo plays at being its file's.
    public func originalLocation(for asset: LibraryAsset) -> OriginalLocation? {
        guard capabilities.contains(.originalLocation) else { return nil }
        let own = Self.location(of: asset.id)
        guard LocationCorrection.between(file: own, location: location(for: asset)) != nil else { return nil }
        return OriginalLocation(coordinate: own)
    }

    /// Photos whose original plays at being in iCloud: their details come without the camera until
    /// a download is allowed, which brings the original "back" for good.
    public var cloudOnlyIDs: Set<LibraryAsset.ID> = []

    /// The albums each photo plays at being in, by identifier; nil for a library without albums,
    /// as a folder is.
    public var albumIDsByAsset: [LibraryAsset.ID: [String]]?

    public func hasAlbums(for _: LibraryAsset) -> Bool {
        albumIDsByAsset != nil
    }

    public func albumIDs(containing asset: LibraryAsset) async -> [String] {
        // The answer comes a moment later, as a real library's does.
        await Task.yield()
        return albumIDsByAsset?[asset.id] ?? []
    }

    /// A made-up camera, so previews show every row of the Info panel.
    public func details(for asset: LibraryAsset, allowingDownload: Bool) async -> AssetDetails {
        if cloudOnlyIDs.contains(asset.id) {
            guard allowingDownload else {
                var partial = AssetDetails(asset)
                partial.fileName = "\(asset.id).jpg"
                partial.isOriginalInCloud = true
                return partial
            }
            cloudOnlyIDs.remove(asset.id)
        }
        return AssetDetails(fileName: "\(asset.id).jpg", metadata: ImageMetadata(
            pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, captureDate: captureDate(for: asset),
            cameraMake: "Qaama", cameraModel: "Sample", lens: "35mm F2", iso: 200, exposureTime: 1 / 250, aperture: 2.8, focalLength: 35,
            location: location(for: asset)
        ))
    }

    /// Turns a photo into a video of that many seconds, to try what lists and steps through both.
    /// Like a library's, it has no player item here and can't be edited.
    public func makeVideo(_ id: LibraryAsset.ID, duration: TimeInterval) {
        update(id) {
            $0.isVideo = true
            $0.duration = duration
            $0.hasEdit = false
        }
    }

    public func editingInput(for asset: LibraryAsset) async throws -> EditingInput {
        guard !asset.isVideo else { throw LibrarySourceError.editingFailed("a video can't be edited") }
        return EditingInput(image: images[asset.id], recipeData: recipes[asset.id])
    }

    public func saveEdit(_ output: EditingOutput, for asset: LibraryAsset) async throws {
        recipes[asset.id] = output.isReset ? nil : output.recipeData
        update(asset.id) { $0.hasEdit = !output.isReset }
    }

    // MARK: - Deleting and duplicating

    /// A photo with everything the source holds about it: what putting it back takes.
    private nonisolated struct Entry: Sendable {
        var asset: LibraryAsset
        var image: CGImage?
        var recipe: Data?
        var snapshots: Data?
        var ownDate: Date?
    }

    private nonisolated enum Step: Sendable {
        case remove([String])
        case insert([Entry])
        case duplicate([String], with: EditingOutput?)
    }

    @ObservationIgnored private lazy var steps = UndoableSteps<Step>(category: "SampleLibrarySource") { [weak self] step in
        self?.perform(step)
    }

    @discardableResult
    public func delete(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> Bool {
        guard capabilities.contains(.deletion) else { throw LibrarySourceError.unsupported(.deletion) }
        let inverse = try await steps.run(.remove(assets.map(\.id)))
        steps.register(inverse, named: assets.count == 1 ? "Delete Photo" : "Delete Photos", with: undoManager)
        return inverse != nil
    }

    public func deletionNotice(for _: [LibraryAsset]) -> String? {
        "Sample photos only exist in memory."
    }

    public func duplicate(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws {
        guard capabilities.contains(.duplication) else { throw LibrarySourceError.unsupported(.duplication) }
        let inverse = try await steps.run(.duplicate(assets.map(\.id), with: nil))
        steps.register(inverse, named: "Duplicate", with: undoManager)
    }

    public func duplicate(_ asset: LibraryAsset, with edit: EditingOutput, undoManager: UndoManager?) async throws {
        guard capabilities.contains(.duplication) else { throw LibrarySourceError.unsupported(.duplication) }
        let inverse = try await steps.run(.duplicate([asset.id], with: edit))
        steps.register(inverse, named: "Duplicate", with: undoManager)
    }

    public func snapshotData(for asset: LibraryAsset) async throws -> Data? {
        snapshots[asset.id]
    }

    public func saveSnapshotData(_ data: Data?, for asset: LibraryAsset) async throws {
        snapshots[asset.id] = data
    }

    private func perform(_ step: Step) -> Step? {
        defer {
            placesVersion += 1
            refresh()
        }
        switch step {
        case let .remove(ids):
            let entries = ids.compactMap { id in
                byID.removeValue(forKey: id).map { Entry(asset: $0, image: images.removeValue(forKey: id), recipe: recipes.removeValue(forKey: id),
                                                         snapshots: snapshots.removeValue(forKey: id), ownDate: ownDates.removeValue(forKey: id)) }
            }
            return entries.isEmpty ? nil : .insert(entries)
        case let .insert(entries):
            for entry in entries {
                insert(entry)
            }
            return entries.isEmpty ? nil : .remove(entries.map(\.asset.id))
        case let .duplicate(ids, edit):
            var copies: [String] = []
            for id in ids {
                guard let original = byID[id] else { continue }
                var number = 1
                var copyID = "\(id)-copy"
                while byID[copyID] != nil {
                    number += 1
                    copyID = "\(id)-copy-\(number)"
                }
                var copy = LibraryAsset(id: copyID, pixelWidth: original.pixelWidth, pixelHeight: original.pixelHeight, creationDate: original.creationDate,
                                        isFavorite: original.isFavorite, rating: original.rating, flag: original.flag, keywords: original.keywords,
                                        modificationDate: original.modificationDate, hasEdit: original.hasEdit, isRAW: original.isRAW,
                                        location: original.location)
                copy.modificationDate = .now
                var recipe = recipes[id]
                if let edit {
                    recipe = edit.isReset ? nil : edit.recipeData
                    copy.hasEdit = !edit.isReset
                }
                insert(Entry(asset: copy, image: images[id], recipe: recipe, snapshots: snapshots[id], ownDate: ownDates[id]))
                copies.append(copyID)
            }
            return copies.isEmpty ? nil : .remove(copies)
        }
    }

    private func insert(_ entry: Entry) {
        let id = entry.asset.id
        byID[id] = entry.asset
        images[id] = entry.image
        recipes[id] = entry.recipe
        snapshots[id] = entry.snapshots
        ownDates[id] = entry.ownDate
    }

    /// Waits for the deletions and copies in flight, undos and redos included; for tests.
    public func waitUntilIdle() async {
        await steps.waitUntilIdle()
    }

    private func update(_ id: String, _ change: (inout LibraryAsset) -> Void) {
        guard var asset = byID[id] else { return }
        change(&asset)
        byID[id] = asset
        // A decision may take the photo in or out of the listing the map shows.
        placesVersion += 1
        refresh()
    }

    private func refresh() {
        let matching = byID.values.filter { query.matches($0) }.sorted(by: query.areInIncreasingOrder)
        assets = AssetCollection(matching)
        videoCount = matching.count(where: \.isVideo)
        timeline = query.sort == .captureDate ? DateTimeline(dates: matching.lazy.map(\.creationDate)) : nil
    }

    /// A two-tone gradient, enough to tell thumbnails apart.
    private static func makeImage(width: Int, height: Int, hue: Double) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let top = CGColor(red: 0.2 + 0.6 * hue, green: 0.4, blue: 0.9 - 0.6 * hue, alpha: 1)
        let bottom = CGColor(red: 0.1, green: 0.3 + 0.4 * hue, blue: 0.2, alpha: 1)
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bottom] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: .zero, options: [])
        }
        return context.makeImage()
    }
}
