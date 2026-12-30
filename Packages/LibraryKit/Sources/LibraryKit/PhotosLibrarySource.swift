import AVFoundation
import CoreGraphics
import CoreLocation
import Foundation
import ImageIOKit
import ObjCSupport
import Observation
import os
import OSLog
import Photos
import UniformTypeIdentifiers

/// "Apple Photos library" source: lists photos and provides their images through PhotoKit.
///
/// Keeps the list in sync with the library through `PHPhotoLibraryChangeObserver`.
///
/// The photos deleted in Qaama (`PhotosTrash`) are still in the Photos library: every listing
/// leaves them out, but the one of the source made to list them, the app's Recently Deleted.
@Observable
public final class PhotosLibrarySource: LibrarySource {
    public private(set) var assets: AssetCollection = .empty
    /// The months of `assets`, when they are sorted by capture date: the first rows as soon as they
    /// are listed, every row once their dates are read in the background (see `rebuildTimeline`).
    public private(set) var timeline: DateTimeline?
    /// Bumped on every library change, so views reading a single asset refresh with the library.
    public private(set) var libraryVersion = 0
    /// Counted off the main actor after each listing: a moment behind `assets`.
    public private(set) var videoCount = 0
    public private(set) var access: PhotoLibraryAccess = .current
    // Duration of the last full listing, for performance tracking.

    public var displayName: String {
        listsTrash ? "Recently Deleted" : album?.title ?? folder?.title ?? "Photos"
    }

    /// A deleted photo is only restored or deleted for good, as in Photos' own Recently Deleted. A
    /// folder of albums is looked at and its photos edited, nothing else: which of its albums a photo
    /// added, copied or removed there belongs to has no answer.
    public var capabilities: Set<LibraryCapability> {
        if listsTrash {
            return [.deletion, .restoration]
        }
        if folder != nil {
            return [.editing]
        }
        let capabilities: Set<LibraryCapability> = [.favorite, .rating, .keywords, .captureDate, .location, .deletion, .duplication, .adding, .editing]
        // The RAW a JPEG replaces goes to the app's Recently Deleted.
        return trash == nil ? capabilities : capabilities.union([.conversion])
    }

    /// Dates and favorite are native; rating filter and sort are too on macOS 27, and so are the edges
    /// of the size filter, confirmed by a probe at load time since PhotoKit doesn't document them. The
    /// product of `pixelWidth` and `pixelHeight` (megapixels) and their comparison (the orientation) are
    /// refused, so they come from the index, which keeps both; the probe still tries them, and PhotoKit
    /// applies them itself where it takes them. Edited isn't native either: the same probe found a predicate
    /// on `hasAdjustments` refused, so it comes from the index, with what follows. File types, the place and the search on names and
    /// keywords come from the local index, and so do the JPEG twins once it has found pairs stored as
    /// two photos. Flags don't exist in Photos.
    public var queryCapabilities: Set<QueryCapability> {
        var supported = nativeCapabilities
        if let index {
            supported.formUnion([.fileType, .place, .edited, .pixelSize, .megapixels, .orientation, .search])
            if !index.snapshot.twinIDs.isEmpty {
                supported.insert(.pairedJPEGs)
            }
        }
        return supported
    }

    private var nativeCapabilities: Set<QueryCapability> = [.favorite, .captureDates, .mediaKind]

    /// Positions come from the index, which reads them from Photos' database. The deleted photos
    /// are listed without a map: they are looked at to be restored or deleted, nothing else.
    public var hasPlaces: Bool {
        index != nil && !listsTrash
    }

    public var placesVersion: Int {
        membershipVersion &+ (index?.contentVersion ?? 0)
    }

    /// Bumped when the listing gains or loses photos. Not `libraryVersion`: Photos reports changes
    /// every second or two while it analyzes or syncs, and most leave the same photos listed.
    private var membershipVersion = 0

    /// The dates of the listing, read off the main actor (1.3 s measured for 74,000 photos) and kept
    /// until the listing gains, loses or reorders photos: Photos reports changes every second or two
    /// while it analyzes or syncs, and most leave every date as it was. Asked twice at once, the
    /// listing is read once.
    public func listingDates() async -> [Date?] {
        guard let fetchResult else { return [] }
        if let listingDatesCache, listingDatesCache.count == fetchResult.count {
            return listingDatesCache
        }
        if let reading = listingDatesReading, reading.result === fetchResult {
            return await reading.task.value
        }
        let clock = ContinuousClock()
        let start = clock.now
        // PhotoKit documents fetch results as safe to read from any thread; this one is only read there.
        let result = UncheckedSendable(fetchResult)
        let byModification = query.sort == .modificationDate
        let task = Task.detached(priority: .userInitiated) {
            var dates: [Date?] = []
            dates.reserveCapacity(result.value.count)
            PhotosFetchEnumeration.forEachAsset(in: result.value) { dates.append(byModification ? $0.modificationDate : $0.creationDate) }
            return dates
        }
        listingDatesReading = (fetchResult, task)
        let dates = await task.value
        // The listing moved on meanwhile: these dates are another listing's.
        if self.fetchResult === fetchResult {
            listingDatesCache = dates
        }
        if listingDatesReading?.result === fetchResult {
            listingDatesReading = nil
        }
        logger.notice("Listing dates: \(dates.count) read in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        return dates
    }

    /// The answer of `listingDates()` for the current listing, while it holds, and the reading under way.
    @ObservationIgnored private var listingDatesCache: [Date?]?
    @ObservationIgnored private var listingDatesReading: (result: PHFetchResult<PHAsset>, task: Task<[Date?], Never>)?

    /// The indexed positions of the photos the query lists.
    ///
    /// The whole library without a filter lists every indexed photo but the hidden JPEG twins: the
    /// index alone answers. Otherwise the listing's identifiers are read off the main actor and the
    /// positions kept are theirs (1.5 s measured for 74,000 photos, nearly all of it PhotoKit handing
    /// out identifiers); a group picked on the map doesn't narrow them, which costs one more listing.
    public func locatedAssets() async -> [LocatedAsset] {
        guard let index, let fetchResult else { return [] }
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let located = try await index.locatedAssets()
            let shown: [LocatedAsset]
            if album == nil, folder == nil, found == nil, query.isUnfiltered {
                let trashed = trash?.ids ?? []
                let hidden = (query.includesPairedJPEGs ? [] : shownSnapshot.twinIDs).union(trashed)
                shown = hidden.isEmpty ? located : await Task.detached(priority: .userInitiated) { located.filter { !hidden.contains($0.id) } }.value
            } else {
                // PhotoKit documents fetch results as safe to read from any thread; this one is only read there.
                let current = UncheckedSendable(fetchResult)
                var whole: PhotosListing?
                if query.onlyAssetIDs != nil {
                    whole = listing(indexMatches: found?.matches)
                    whole?.query.onlyAssetIDs = nil
                }
                shown = await Task.detached(priority: .userInitiated) { [whole] in
                    let listed = Set(PhotoKitIndexLibrary.identifiers(of: whole?.fetch() ?? current.value))
                    return located.filter { listed.contains($0.id) }
                }.value
            }
            logger.notice("Places: \(shown.count) listed photos have a position (\(located.count) in the index), read in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return shown
        } catch {
            logger.error("Couldn't read the positions: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    public var indexingProgress: IndexingProgress? {
        index?.progress
    }

    /// Search, the place filter and the hiding of JPEG twins wait for the index; the RAW set is
    /// complete from the start.
    public var indexingNotice: String? {
        guard indexingProgress != nil else { return nil }
        let lookup = lookup
        if !lookup.text.isEmpty {
            return "Still indexing the Photos library: the search only covers the photos indexed so far."
        }
        if lookup.place != nil {
            return "Still indexing the Photos library: the location filter only covers the photos indexed so far."
        }
        if lookup.edits != nil {
            return "Still indexing the Photos library: the edits filter only covers the photos indexed so far."
        }
        if lookup.keywords != nil {
            return "Still indexing the Photos library: only the photos indexed so far are listed by keyword."
        }
        if lookup.fileTypes != nil {
            return "Still indexing the Photos library: the file type filter only covers the photos indexed so far."
        }
        if lookup.pixelSize != nil {
            return "Still indexing the Photos library: the size filter only covers the photos indexed so far."
        }
        if lookup.orientation != nil {
            return "Still indexing the Photos library: the orientation filter only covers the photos indexed so far."
        }
        if query.filters.fileTypes != [.raw], !query.includesPairedJPEGs {
            return "Still indexing the Photos library: some JPEG twins of RAW photos may show until it finishes."
        }
        return nil
    }

    /// The query the photos in place were listed for.
    private var listedQuery = LibraryQuery.default

    public var isApplyingQuery: Bool {
        listedQuery != query
    }

    public var query = LibraryQuery.default {
        didSet {
            guard query != oldValue else { return }
            guard fetchResult != nil else {
                // Nothing is listed without access: no listing will ever answer this query.
                if access == .denied {
                    listedQuery = query
                }
                return
            }
            queryChanged()
        }
    }

    private var fetchResult: PHFetchResult<PHAsset>?
    /// PHAssets fetched by identifier, kept for image requests and edits: filled by the lookups
    /// themselves (a thumbnail's, a command's on the selection), not by building rows. Not observed: it
    /// is filled while views are being built, and mutating observed state there would invalidate them in a loop.
    @ObservationIgnored private var materialized: [String: PHAsset] = [:]
    /// Resource kinds per asset, found once per session; PhotoKit has no predicate for them.
    @ObservationIgnored private var resourceInfos: [String: AssetResourceInfo] = [:]
    private let imageManager = PHCachingImageManager()
    private var changeRelay: PhotoLibraryChangeRelay?
    /// Editing inputs kept alive while a photo is open: they hold the access to the original file.
    private var editingInputs: [String: PHContentEditingInput] = [:]
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotosLibrarySource")

    /// The album this source shows, or nil for the whole library.
    public let album: PhotosAlbum?
    /// The folder of albums this source shows, every album under it together, or nil.
    public let folder: PhotosAlbumFolder?
    /// What the photos of `folder` were gathered from for the listing in place, watched for changes.
    @ObservationIgnored private var folderMembers: PhotosFolderMembers?
    /// What PhotoKit can't filter on; shared by every Photos source. Nil leaves those filters out.
    private let index: PhotosIndex?
    /// The index answers the current listing was built with; a newer snapshot triggers a refetch.
    @ObservationIgnored private var listedSnapshot = PhotosIndexSnapshot()
    /// The same without the pairs one half of which was deleted: what the photos listed are told from.
    @ObservationIgnored private var shownSnapshot = PhotosIndexSnapshot()
    /// What the index was last asked and the assets it found; nil when the listing asks it nothing.
    @ObservationIgnored private var found: (lookup: IndexLookup, matches: [String])?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// The reading of the dates in progress, and its number: a reading the listing has outrun is dropped.
    @ObservationIgnored private var timelineTask: Task<Void, Never>?
    @ObservationIgnored private var timelineGeneration = 0
    /// A listing costs tens of ms: one per pause in typing or in dragging the radius of a place, not
    /// one per keystroke.
    private static let typingDelay = Duration.milliseconds(150)

    /// What a listing asks the index before PhotoKit: the words searched, the place filtered by,
    /// whether the photos must have been edited, and the keywords of the scope (PhotoKit can't
    /// query keywords).
    private struct IndexLookup: Equatable {
        var text = ""
        var place: PlaceFilter?
        var edits: EditsFilter?
        var keywords: Set<String>?
        var fileTypes: Set<PhotoFileType>?
        /// Whether a RAW stands for its JPEG twin; only told when `fileTypes` are asked.
        var pairsShowAsOne = true
        /// The size and the orientation, when PhotoKit can't apply them itself.
        var pixelSize: PixelSizeFilter?
        var orientation: OrientationFilter?

        var isEmpty: Bool {
            text.isEmpty && place == nil && edits == nil && keywords == nil && fileTypes == nil && pixelSize == nil && orientation == nil
        }

        func run(on index: PhotosIndex) async throws -> [String]? {
            try await index.search(text, within: place, edits: edits, keywords: keywords, fileTypes: fileTypes, pairsShowAsOne: pairsShowAsOne,
                                   pixelSize: pixelSize, orientation: orientation)
        }
    }

    /// The photos deleted in Qaama; shared by every Photos source. Nil lists every photo of the library.
    private let trash: PhotosTrash?
    /// True for the source that lists the deleted photos instead of leaving them out.
    public let listsTrash: Bool
    /// The version of the trash the current listing was built with; another triggers a refetch.
    @ObservationIgnored private var listedTrashVersion = 0
    /// The version of the trash the latest listing started was built with, applied or not yet: a
    /// deletion tells twice (the caller, then the trash), and the second needs no other listing.
    @ObservationIgnored private var requestedTrashVersion = 0
    /// Numbers the listings started (the first, refetches, searches): only the latest is applied.
    @ObservationIgnored private var listingGate = ListingGate()

    /// `listsTrash` makes the source of the photos in `trash`: the app's Recently Deleted.
    public init(album: PhotosAlbum? = nil, index: PhotosIndex? = nil, trash: PhotosTrash? = nil, listsTrash: Bool = false) {
        self.album = album
        folder = nil
        self.index = index
        self.trash = trash
        self.listsTrash = listsTrash && trash != nil
    }

    /// The source of the photos of every album under `folder`, at any depth, each photo once.
    public init(folder: PhotosAlbumFolder, index: PhotosIndex? = nil, trash: PhotosTrash? = nil) {
        album = nil
        self.folder = folder
        self.index = index
        self.trash = trash
        listsTrash = false
    }

    /// Requests access if needed, then loads the photos, newest first, and starts tracking changes.
    public func load() async {
        guard fetchResult == nil else { return }
        let session = session
        let access = await PhotoLibraryAccess.request()
        guard session == self.session else { return }
        self.access = access
        logger.notice("Photo library access: \(String(describing: self.access), privacy: .public)")
        guard access == .authorized || access == .limited else {
            assets = .empty
            listedQuery = query
            return
        }

        probeNativeQueries()
        // The RAW set and the pairs already known take a few tens of ms; the rest runs in the background.
        await index?.start()
        guard session == self.session else { return }
        if !followsIndex {
            followsIndex = true
            followIndex()
        }
        await trash?.load()
        guard session == self.session else { return }
        if !followsTrash {
            followsTrash = true
            followTrash()
        }
        forgetMissingTrash()
        let lookup = lookup
        if let index, !lookup.isEmpty {
            let matches = await (try? lookup.run(on: index)) ?? []
            guard session == self.session else { return }
            found = (lookup, matches)
        }
        let clock = ContinuousClock()
        let start = clock.now
        let (listing, ticket) = startListing(indexMatches: found?.matches)
        let result = await Self.fetch(listing)
        guard session == self.session else { return }
        // Nothing else lists before the first listing is in place; a second load may have, though.
        if listingGate.admits(ticket) {
            apply(result, for: listing)
        }
        logger.notice("Fetched \(self.assets.count) photos in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        catchUp(after: listing)

        if changeRelay == nil {
            changeRelay = PhotoLibraryChangeRelay { [weak self] change in
                self?.handle(change)
            }
        }
    }

    /// Lets go of the listing and stops following the library, until `load()` is called again: the
    /// app no longer uses the Photos library. An edit being saved still is, and undoing a change
    /// made before still works: both reach their photo by its identifier.
    func unload() {
        session += 1
        // Outdates the listing under way.
        _ = listingGate.issue()
        changeRelay = nil
        searchTask?.cancel()
        searchTask = nil
        timelineTask?.cancel()
        timelineTask = nil
        timelineGeneration += 1
        imageManager.stopCachingImagesForAllAssets()
        prefetched = 0 ..< 0
        guard fetchResult != nil else { return }
        fetchResult = nil
        folderMembers = nil
        found = nil
        materialized = [:]
        listingDatesCache = nil
        listingDatesReading = nil
        listedQuery = query
        timeline = nil
        assets = .empty
        videoCount = 0
        libraryVersion += 1
        membershipVersion += 1
    }

    /// Bumped by `unload()`, for a `load()` under way to stop there.
    @ObservationIgnored private var session = 0
    /// Whether the index and the trash are followed already: once is enough, whatever the number of
    /// times the source is loaded. Without a listing, what they tell is ignored.
    @ObservationIgnored private var followsIndex = false
    @ObservationIgnored private var followsTrash = false

    /// Photos' own favorite, the heart its library and Favorites album show.
    public func setFavorite(_ isFavorite: Bool, for asset: LibraryAsset) async throws {
        try await writeBatched(.favorite(isFavorite), to: asset)
    }

    /// Sets the star rating (0 to 5) of a photo, stored natively by Photos (macOS 27). The list is
    /// refreshed through the change observer once Photos commits the change.
    public func setRating(_ rating: Int, for asset: LibraryAsset) async throws {
        try await writeBatched(.rating(rating), to: asset)
    }

    public func captureDate(for asset: LibraryAsset) -> Date? {
        phAsset(for: asset.id)?.creationDate
    }

    /// Photos keeps the date in its database, apart from the original, as its own Adjust Date & Time
    /// does; the list is refreshed through the change observer. Photos has no "back to the file's date":
    /// a nil date is refused.
    public func setCaptureDate(_ date: Date?, for asset: LibraryAsset) async throws {
        try await writeBatched(.captureDate(date), to: asset)
    }

    /// Photos keeps the position in its database, apart from the original, as its own Assign Location
    /// does; the list and the map are refreshed through the change observer and the index. Nil removes
    /// the position: Photos keeps no other to go back to.
    public func setLocation(_ location: GeoCoordinate?, for asset: LibraryAsset) async throws {
        try await writeBatched(.location(location), to: asset)
    }

    /// One transaction for many photos: Photos takes some 7 ms per transaction and tells the change
    /// observer of each (measured: 573 ratings one by one in 4.5 s). Transactions hold a few hundred
    /// photos each, so a failure costs no more than that many, and the observer hears of them as they
    /// go. Keywords are read for all photos at once, off the main actor, to know what to add and remove.
    public func write(_ changes: [AssetChangeRequest]) async -> [Int: any Error] {
        let clock = ContinuousClock()
        let start = clock.now
        let found = Dictionary(phAssets(for: changes.map(\.asset.id)).map { ($0.localIdentifier, $0) }) { first, _ in first }
        var failures: [Int: any Error] = [:]
        var edits: [(index: Int, edit: PhotoEdit)] = []
        var keywordRequests: [(index: Int, asset: PHAsset, wanted: [String])] = []
        for (index, request) in changes.enumerated() {
            guard let phAsset = found[request.asset.id] else {
                failures[index] = LibrarySourceError.assetUnavailable
                continue
            }
            switch request.change {
            case let .favorite(isFavorite):
                edits.append((index, PhotoEdit(asset: phAsset, kind: .favorite(isFavorite))))
            case let .rating(rating):
                guard let value = PHAsset.Rating(rawValue: min(max(rating, 0), 5)) else {
                    failures[index] = LibrarySourceError.editingFailed("No such rating")
                    continue
                }
                edits.append((index, PhotoEdit(asset: phAsset, kind: .rating(value))))
            case .flag:
                failures[index] = LibrarySourceError.unsupported(.flag)
            case let .keywords(keywords):
                keywordRequests.append((index, phAsset, keywords))
            case let .captureDate(date):
                guard let date else {
                    failures[index] = LibrarySourceError.editingFailed("Photos needs a date")
                    continue
                }
                edits.append((index, PhotoEdit(asset: phAsset, kind: .captureDate(date))))
            case let .location(location):
                let place = location.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
                edits.append((index, PhotoEdit(asset: phAsset, kind: .location(place))))
            }
        }
        edits += await Self.keywordEdits(keywordRequests)
        await failures.merge(perform(edits)) { first, _ in first }
        logger.notice("Wrote \(edits.count) changes, \(failures.count) failed, in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        return failures
    }

    /// What to add and take away for each photo to hold the keywords wanted, read for all photos at
    /// once off the main actor; nothing for a photo that holds them already.
    private static func keywordEdits(_ requests: [(index: Int, asset: PHAsset, wanted: [String])]) async -> [(index: Int, edit: PhotoEdit)] {
        guard !requests.isEmpty else { return [] }
        let assets = requests.map(\.asset)
        let current = await Task.detached { assets.map { Set($0.extendedMetadata.keywords) } }.value
        var edits: [(index: Int, edit: PhotoEdit)] = []
        for (request, current) in zip(requests, current) {
            let wanted = Set(request.wanted)
            let added = wanted.subtracting(current)
            let removed = current.subtracting(wanted)
            guard !added.isEmpty || !removed.isEmpty else { continue }
            edits.append((request.index, PhotoEdit(asset: request.asset, kind: .keywords(added: Array(added), removed: Array(removed)))))
        }
        return edits
    }

    /// Performs the edits in transactions of `photosPerTransaction` photos at most and returns the
    /// errors by the edits' indices.
    private func perform(_ edits: [(index: Int, edit: PhotoEdit)]) async -> [Int: any Error] {
        var failures: [Int: any Error] = [:]
        var transactions = 0
        for chunk in stride(from: 0, to: edits.count, by: Self.photosPerTransaction).map({ Array(edits[$0 ..< min($0 + Self.photosPerTransaction, edits.count)]) }) {
            let batch = chunk.map(\.edit)
            do {
                try await PHPhotoLibrary.shared().performChanges { @Sendable in
                    batch.forEach { $0.perform() }
                }
            } catch {
                chunk.forEach { failures[$0.index] = error }
            }
            transactions += 1
        }
        // The observer drops them too, but only once Photos has told: a command that follows reads them before.
        for edit in edits.map(\.edit) where edit.changesListedValues {
            materialized[edit.asset.localIdentifier] = nil
        }
        logger.debug("Performed \(edits.count) changes in \(transactions) transactions")
        return failures
    }

    /// How many photos one Photos transaction changes at most.
    private static let photosPerTransaction = 500

    /// A change to one photo of Photos, as a change request performs it on PhotoKit's queue. PHAsset is an
    /// immutable, Sendable snapshot, and CLLocation is immutable and Sendable: both are safe to hand over.
    private nonisolated struct PhotoEdit: Sendable {
        enum Kind: Sendable {
            case favorite(Bool)
            case rating(PHAsset.Rating)
            case keywords(added: [String], removed: [String])
            case captureDate(Date)
            case location(CLLocation?)
        }

        var asset: PHAsset
        var kind: Kind

        /// The date and the place are read from the asset the cache holds; it must be read again.
        var changesListedValues: Bool {
            switch kind {
            case .captureDate, .location: true
            case .favorite, .rating, .keywords: false
            }
        }

        /// Only inside a `performChanges` block.
        func perform() {
            let request = PHAssetChangeRequest(for: asset)
            switch kind {
            case let .favorite(isFavorite): request.isFavorite = isFavorite
            case let .rating(rating): request.rating = rating
            case let .keywords(added, removed):
                added.forEach { request.addKeyword($0) }
                removed.forEach { request.removeKeyword($0) }
            case let .captureDate(date): request.creationDate = date
            case let .location(place): request.location = place
            }
        }
    }

    /// Photos stores a RAW + JPEG pair as one asset with two resources. Listing them costs one request per
    /// asset, so it happens for the tiles on screen only and the answer is cached.
    public func resourceInfo(for asset: LibraryAsset) async -> AssetResourceInfo {
        if let cached = resourceInfos[asset.id] {
            return cached.pairing(with: asset)
        }
        guard let phAsset = phAsset(for: asset.id) else { return AssetResourceInfo(asset) }
        let info = await Task.detached {
            AssetResourceInfo(resources: PHAssetResource.assetResources(for: phAsset))
        }.value
        resourceInfos[asset.id] = info
        return info.pairing(with: asset)
    }

    /// The original as Photos received it: its main file (`.photo`, the JPEG of a RAW + JPEG pair, as
    /// Photos shows it), else the RAW of a pair taken as RAW (`.alternatePhoto`), downloaded from
    /// iCloud when needed.
    public func writeOriginal(of asset: LibraryAsset, into directory: URL) async throws -> URL {
        guard let phAsset = phAsset(for: asset.id), let resource = Self.original(among: PHAssetResource.assetResources(for: phAsset)) else {
            throw LibrarySourceError.assetUnavailable
        }
        let url = directory.appendingPathComponent(Self.fileName(of: resource))
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let clock = ContinuousClock()
        let start = clock.now
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
        logger.notice("Original of \(asset.id, privacy: .public) written in \(clock.now - start, privacy: .public)")
        return url
    }

    /// The main file and, for a RAW + JPEG pair, the other one (`.alternatePhoto`), as Photos'
    /// Export Unmodified Original gives them.
    public func writeOriginalFiles(of asset: LibraryAsset, into directory: URL) async throws -> [URL] {
        guard let phAsset = phAsset(for: asset.id) else { throw LibrarySourceError.assetUnavailable }
        let resources = PHAssetResource.assetResources(for: phAsset).filter { $0.type == .photo || $0.type == .alternatePhoto || $0.type == .video }
        guard !resources.isEmpty else { throw LibrarySourceError.assetUnavailable }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let clock = ContinuousClock()
        let start = clock.now
        var urls: [URL] = []
        for resource in resources {
            let url = directory.appendingPathComponent(Self.fileName(of: resource))
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
            urls.append(url)
        }
        logger.notice("\(urls.count) original files of \(asset.id, privacy: .public) written in \(clock.now - start, privacy: .public)")
        return urls
    }

    /// From the listing's cache when the Info panel has read it, else from Photos' database, a
    /// lookup of a few milliseconds on the main actor.
    public func originalFileName(for asset: LibraryAsset) -> String? {
        if let known = resourceInfos[asset.id]?.originalFileName {
            return known
        }
        guard let phAsset = phAsset(for: asset.id) else { return nil }
        return Self.original(among: PHAssetResource.assetResources(for: phAsset)).map(Self.fileName(of:))
    }

    private nonisolated static func original(among resources: [PHAssetResource]) -> PHAssetResource? {
        resources.first { $0.type == .photo } ?? resources.first { $0.type == .alternatePhoto } ?? resources.first { $0.type == .video }
    }

    private nonisolated static func fileName(of resource: PHAssetResource) -> String {
        resource.filename ?? "Photo.\(UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? "jpg")"
    }

    /// Photos' database knows the file name, the dimensions, the date and the place (as the user may
    /// have corrected them in Photos, so they win over the header's). The camera settings are in the
    /// original's header, which is read only when the original is on this Mac: most are in iCloud, and
    /// selecting a photo in the grid must not download one. With `allowingDownload`, Photos fetches the
    /// whole original first, and keeps it on disk for as long as it sees fit.
    public func details(for asset: LibraryAsset, allowingDownload: Bool) async -> AssetDetails {
        guard let phAsset = phAsset(for: asset.id) else { return AssetDetails(asset) }
        let clock = ContinuousClock()
        let start = clock.now
        var details = AssetDetails(asset)
        if let known = resourceInfos[asset.id]?.originalFileName {
            details.fileName = known
        } else {
            details.fileName = await Task.detached { phAsset.extendedMetadata.originalFilename }.value
        }
        let original = asset.isVideo ? await Self.videoHeader(of: phAsset, allowingDownload: allowingDownload)
            : await Self.originalHeader(of: phAsset, allowingDownload: allowingDownload)
        if var header = original.header {
            // How long Photos says the video plays, should the file not tell.
            header.duration = header.duration ?? details.metadata?.duration
            details.metadata = header
        } else {
            details.isOriginalInCloud = original.isMissing
        }
        // The date in Photos' database is the one the user sees and corrects; the header keeps the camera's.
        if let date = self.phAsset(for: asset.id)?.creationDate {
            details.metadata?.captureDate = date
        }
        if let place = phAsset.geoCoordinate {
            details.metadata?.location = place
        }
        let outcome = original.header != nil ? "header read" : (original.isMissing ? "original not on disk" : "no header")
        logger.notice("Details of \(asset.id, privacy: .public)\(allowingDownload ? " with download" : "", privacy: .public): \(outcome, privacy: .public) in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        if let failure = original.failure {
            logger.error("Original of \(asset.id, privacy: .public) unavailable: \(failure, privacy: .public)")
        }
        return details
    }

    /// What a video says of itself (`VideoMetadataReader`): read from the disk when Photos has the
    /// video there, and with `allowingDownload` from iCloud, which streams what is read rather
    /// than fetching the whole video. `isMissing` and `failure` as for a photo's header.
    private nonisolated static func videoHeader(of phAsset: PHAsset, allowingDownload: Bool) async
        -> (header: ImageMetadata?, isMissing: Bool, failure: String?)
    {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = allowingDownload
        options.deliveryMode = .automatic
        // As it is shown: the version an edit made in Photos left.
        options.version = .current
        let manager = PHImageManager.default()
        let requestID = OSAllocatedUnfairLock<PHImageRequestID?>(initialState: nil)
        // AVAsset isn't Sendable; PhotoKit hands it over once and only the reading below touches it.
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<(video: UncheckedSendable<AVAsset>?, isMissing: Bool, failure: String?), Never>) in
                let id = manager.requestAVAsset(forVideo: phAsset, options: options) { @Sendable video, _, info in
                    let wasCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    let failure = (info?[PHImageErrorKey] as? NSError)?.localizedDescription
                    continuation.resume(returning: (video.map { UncheckedSendable($0) }, video == nil && !wasCancelled, failure))
                }
                requestID.withLock { $0 = id }
                if Task.isCancelled {
                    manager.cancelImageRequest(id)
                }
            }
        } onCancel: {
            if let id = requestID.withLock({ $0 }) {
                manager.cancelImageRequest(id)
            }
        }
        guard let video = answer.video else { return (nil, answer.isMissing, answer.failure) }
        let header = try? await VideoMetadataReader.read(video.value)
        return (header, false, nil)
    }

    /// The header of the original: from the disk when Photos has it there, from iCloud only when
    /// `allowingDownload` is true. `isMissing` tells that Photos handed no original over (it is in
    /// iCloud, or its download failed, with the reason in `failure`).
    /// Cancelling the task cancels the request: selections can move faster than Photos answers.
    private nonisolated static func originalHeader(of phAsset: PHAsset, allowingDownload: Bool) async
        -> (header: ImageMetadata?, isMissing: Bool, failure: String?)
    {
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = allowingDownload
        // Same choice as for editing: the original when the last edit is Qaama's, so both show the same header.
        options.canHandleAdjustmentData = { @Sendable data in data.formatIdentifier == EditingFormat.identifier }

        let requestID = OSAllocatedUnfairLock<PHContentEditingInputRequestID?>(initialState: nil)
        // PHContentEditingInput isn't Sendable; PhotoKit hands it over once and only the header read below touches it.
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<(input: UncheckedSendable<PHContentEditingInput>?, isMissing: Bool, failure: String?), Never>) in
                let id = phAsset.requestContentEditingInput(with: options) { @Sendable input, info in
                    // No input, and not because the selection moved on: the original isn't here.
                    let wasCancelled = (info[PHContentEditingInputCancelledKey] as? Bool) ?? false
                    let failure = (info[PHContentEditingInputErrorKey] as? NSError)?.localizedDescription
                    continuation.resume(returning: (input.map { UncheckedSendable($0) }, input == nil && !wasCancelled, failure))
                }
                requestID.withLock { $0 = id }
                // Cancelled before the request had an identifier to cancel.
                if Task.isCancelled {
                    phAsset.cancelContentEditingInputRequest(id)
                }
            }
        } onCancel: {
            if let id = requestID.withLock({ $0 }) {
                phAsset.cancelContentEditingInputRequest(id)
            }
        }
        guard let input = answer.input else { return (nil, answer.isMissing, answer.failure) }
        // The input holds the access to the file: it must live until the header is read.
        let header = await Task.detached(priority: .userInitiated) {
            input.value.fullSizeImageURL.flatMap { try? ImageMetadataReader.read($0) }
        }.value
        return (header, false, nil)
    }

    /// Keywords live in Photos' extended metadata, fetched per asset rather than for the whole listing.
    public func keywords(for asset: LibraryAsset) async -> [String] {
        guard let phAsset = phAsset(for: asset.id) else { return [] }
        return await Task.detached { phAsset.extendedMetadata.keywords }.value
    }

    public func setKeywords(_ keywords: [String], for asset: LibraryAsset) async throws {
        try await writeBatched(.keywords(keywords), to: asset)
    }

    public func hasAlbums(for _: LibraryAsset) -> Bool {
        true
    }

    /// One request to Photos' database per photo, off the main actor. Every kind of album is asked
    /// for (the user's, shared, synced): the caller keeps those it lists.
    public func albumIDs(containing asset: LibraryAsset) async -> [String] {
        guard let phAsset = phAsset(for: asset.id) else { return [] }
        return await Task.detached {
            var ids: [String] = []
            PHAssetCollection.fetchAssetCollectionsContaining(phAsset, with: .album, options: nil).enumerateObjects { album, _, _ in
                ids.append(album.localIdentifier)
            }
            return ids
        }.value
    }

    /// Thumbnail for a square of `pixelSize`; PhotoKit sizes it to fill or to fit that square.
    public func thumbnail(for asset: LibraryAsset, pixelSize: CGSize, fit: ThumbnailFit) async -> CGImage? {
        await requestImage(for: asset, targetSize: pixelSize, contentMode: fit.contentMode)
    }

    /// Full-resolution image as Photos delivers it (Photos adjustments included).
    /// The video as Photos shows it, its edits included, streamed from iCloud when the original
    /// isn't on the disk: nothing is downloaded to look at it.
    public func playerItem(for asset: LibraryAsset) async -> AVPlayerItem? {
        guard asset.isVideo, let phAsset = phAsset(for: asset.id) else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        let manager = imageManager
        let logger = logger
        let id = asset.id
        // PhotoKit hands the item over once, on a queue of its own, and keeps nothing of it.
        let item: UncheckedSendable<AVPlayerItem?> = await withCheckedContinuation { continuation in
            manager.requestPlayerItem(forVideo: phAsset, options: options) { @Sendable item, info in
                if item == nil {
                    let reason = (info?[PHImageErrorKey] as? any Error)?.localizedDescription ?? "no reason given"
                    logger.error("No player item for \(id, privacy: .public): \(reason, privacy: .public)")
                }
                continuation.resume(returning: UncheckedSendable(item))
            }
        }
        return item.value
    }

    public func fullSizeImage(for asset: LibraryAsset) async -> CGImage? {
        await requestImage(for: asset, targetSize: PHImageManagerMaximumSize, contentMode: .aspectFit)
    }

    /// Warms the thumbnail cache for photos about to appear on screen.
    /// Keeps PhotoKit's cache warm for a window of rows around what is on screen, and drops what scrolled
    /// far away. Called for every visible tile, so it only acts when the window moves by a few rows.
    /// PhotoKit caches by size and content mode: when the grid is zoomed or switches between square and
    /// whole thumbnails, what was cached is of no use and is dropped as a whole.
    public func prefetchThumbnails(around index: Int, pixelSize: CGSize, fit: ThumbnailFit) {
        guard let fetchResult else { return }
        let count = fetchResult.count
        guard count > 0 else { return }
        let request = PrefetchRequest(pixelSize: pixelSize, fit: fit)
        if request != prefetchedRequest {
            imageManager.stopCachingImagesForAllAssets()
            prefetched = 0 ..< 0
            prefetchedRequest = request
        }
        let desired = max(0, index - Self.prefetchWindow / 2) ..< min(count, index + Self.prefetchWindow)
        guard abs(desired.lowerBound - prefetched.lowerBound) >= Self.prefetchStep
            || abs(desired.upperBound - prefetched.upperBound) >= Self.prefetchStep
            || prefetched.isEmpty else { return }

        let options = Self.requestOptions()
        let toStart = desired.filter { !prefetched.contains($0) }.map { fetchResult.object(at: $0) }
        let toStop = prefetched.filter { !desired.contains($0) && $0 < count }.map { fetchResult.object(at: $0) }
        if !toStop.isEmpty {
            imageManager.stopCachingImages(for: toStop, targetSize: pixelSize, contentMode: fit.contentMode, options: options)
        }
        if !toStart.isEmpty {
            imageManager.startCachingImages(for: toStart, targetSize: pixelSize, contentMode: fit.contentMode, options: options)
        }
        prefetched = desired
    }

    /// Rows kept warm around the visible one, and how far the window must move before it is updated.
    private static let prefetchWindow = 60
    private static let prefetchStep = 10
    @ObservationIgnored private var prefetched: Range<Int> = 0 ..< 0
    /// What the warm thumbnails were asked at; a different request empties the cache.
    private struct PrefetchRequest: Equatable {
        var pixelSize: CGSize
        var fit: ThumbnailFit
    }

    @ObservationIgnored private var prefetchedRequest: PrefetchRequest?

    // MARK: - Editing (PHAdjustmentData)

    /// Asks Photos for the original (RAW included) and for Qaama's own adjustment data, if the photo
    /// was last edited here. Edits made by other apps are baked into the image Photos hands back.
    /// Cancelling the task cancels the request and drops what it hands over. Photos still ends the
    /// download of an original in iCloud, and answers only then (seen in its log on macOS 27.3).
    public func editingInput(for asset: LibraryAsset) async throws -> EditingInput {
        guard !asset.isVideo else { throw LibrarySourceError.editingFailed("a video can't be edited") }
        guard let phAsset = phAsset(for: asset.id) else { throw LibrarySourceError.assetUnavailable }
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = true
        options.canHandleAdjustmentData = { @Sendable data in data.formatIdentifier == EditingFormat.identifier }

        // PHContentEditingInput isn't Sendable; PhotoKit hands it over once and we only touch it on the main actor afterwards.
        let requestID = OSAllocatedUnfairLock<PHContentEditingInputRequestID?>(initialState: nil)
        let input = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UncheckedSendable<PHContentEditingInput>, Error>) in
                let id = phAsset.requestContentEditingInput(with: options) { @Sendable input, info in
                    if let input {
                        continuation.resume(returning: UncheckedSendable(input))
                    } else if (info[PHContentEditingInputCancelledKey] as? Bool) ?? false {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        let reason = (info[PHContentEditingInputErrorKey] as? NSError)?.localizedDescription ?? "no original available"
                        continuation.resume(throwing: LibrarySourceError.editingFailed(reason))
                    }
                }
                requestID.withLock { $0 = id }
                // Cancelled before the request had an identifier to cancel.
                if Task.isCancelled {
                    phAsset.cancelContentEditingInputRequest(id)
                }
            }
        } onCancel: {
            if let id = requestID.withLock({ $0 }) {
                phAsset.cancelContentEditingInputRequest(id)
            }
        }.value
        // Handed over as it was being cancelled: the photo may have been asked for again since, and
        // what this one would release is what that one holds.
        try Task.checkCancellation()
        editingInputs[asset.id] = input
        let recipeData = input.adjustmentData?.formatIdentifier == EditingFormat.identifier ? input.adjustmentData?.data : nil
        logger.notice("Editing input for \(asset.id, privacy: .public): file \(input.fullSizeImageURL?.pathExtension ?? "none", privacy: .public), recipe \(recipeData != nil)")
        return EditingInput(imageURL: input.fullSizeImageURL, image: input.displaySizeImage?.asCGImage, recipeData: recipeData)
    }

    /// Stores the recipe as `PHAdjustmentData` and the rendered JPEG as the photo's current version,
    /// the standard non-destructive path: Photos keeps the original and can revert at any time.
    public func saveEdit(_ output: EditingOutput, for asset: LibraryAsset) async throws {
        guard let phAsset = phAsset(for: asset.id) else { throw LibrarySourceError.assetUnavailable }
        guard let input = editingInputs[asset.id] else { throw LibrarySourceError.editingFailed("the photo wasn't opened for editing") }
        if output.isReset {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                PHAssetChangeRequest(for: phAsset).revertAssetContentToOriginal()
            }
            logger.notice("Reverted \(asset.id, privacy: .public) to its original in Photos")
            return
        }

        let editingOutput = PHContentEditingOutput(contentEditingInput: input)
        editingOutput.adjustmentData = PHAdjustmentData(
            formatIdentifier: EditingFormat.identifier,
            formatVersion: EditingFormat.version,
            data: output.recipeData
        )
        do {
            try output.renderedJPEG.write(to: editingOutput.renderedContentURL, options: .atomic)
        } catch {
            throw LibrarySourceError.editingFailed(error.localizedDescription)
        }
        // Same story as above: the output is built here and consumed once by PhotoKit's change block.
        nonisolated(unsafe) let pendingOutput = editingOutput
        try await PHPhotoLibrary.shared().performChanges { @Sendable in
            PHAssetChangeRequest(for: phAsset).contentEditingOutput = pendingOutput
        }
        logger.notice("Saved edit to Photos for \(asset.id, privacy: .public)")
    }

    /// Photos renders its thumbnails with the saved edit itself, so there is nothing to apply.
    public func savedRecipeData(for _: LibraryAsset) async -> Data? {
        nil
    }

    /// Releases the original file access once the editor closes.
    public func endEditing(_ asset: LibraryAsset) {
        editingInputs[asset.id] = nil
    }

    // MARK: - Deleting and duplicating

    /// One change to the photos themselves that an undo can revert: copies made, and those copies
    /// deleted again.
    private nonisolated enum CopyStep: Sendable {
        /// `edits`, by photo, are those the copies get in place of the photo's own.
        case duplicate([String], edits: [String: EditingOutput])
        /// `originals` and `edits` are what the copies were made from: what making them again takes.
        case deleteCopies([String], originals: [String], edits: [String: EditingOutput])
        /// Photos made by an import, to delete: the files they came from are gone, so nothing
        /// makes them again.
        case deleteImported([String])
    }

    /// The copies in flight and their undos.
    @ObservationIgnored private lazy var copySteps = UndoableSteps<CopyStep>(category: "PhotosLibrarySource") { [weak self] step in
        guard let self else { throw LibrarySourceError.assetUnavailable }
        return try await perform(step)
    }

    /// The photos are noted in the app's Recently Deleted and leave every listing at once; they stay
    /// in the Photos library, so nothing is asked and an undo brings them back. From Recently
    /// Deleted itself they are deleted from the Photos library: Photos asks the user by itself,
    /// then keeps them in its own Recently Deleted for thirty days, out of PhotoKit's reach, so
    /// no undo is registered. Without a trash (previews), every deletion is of that second kind.
    @discardableResult
    public func delete(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> Bool {
        let ids = withHiddenTwins(assets.map(\.id))
        if let trash, !listsTrash {
            trash.trash(ids, noun: MediaNoun(assets), undoManager: undoManager)
            logger.notice("Moved \(ids.count) photos to Recently Deleted")
        } else {
            guard try await PhotoKitAssetChanges.delete(ids) else { return false }
            trash?.forget(ids)
            for id in ids {
                materialized[id] = nil
                resourceInfos[id] = nil
            }
        }
        for id in ids {
            editingInputs[id] = nil
        }
        // Now rather than once the trash has told: the caller acts on the listing next.
        await trashChangedAndListed()
        return true
    }

    /// Puts deleted photos back in the library, as one undoable step. Only Recently Deleted does.
    public func restore(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws {
        guard let trash, listsTrash else { throw LibrarySourceError.unsupported(.restoration) }
        let ids = withHiddenTwins(assets.map(\.id))
        trash.restore(ids, undoManager: undoManager)
        logger.notice("Restored \(ids.count) photos from Recently Deleted")
        await trashChangedAndListed()
    }

    /// The copy is a new photo made from the original's files, edit included, added to the album
    /// on screen when there is one. Undoing deletes the copies, which Photos asks the user about.
    public func duplicate(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws {
        let inverse = try await copySteps.run(.duplicate(withHiddenTwins(assets.map(\.id)), edits: [:]))
        copySteps.register(inverse, named: "Duplicate", with: undoManager)
    }

    public func duplicate(_ asset: LibraryAsset, with edit: EditingOutput, undoManager: UndoManager?) async throws {
        let inverse = try await copySteps.run(.duplicate(withHiddenTwins([asset.id]), edits: [asset.id: edit]))
        copySteps.register(inverse, named: "Duplicate", with: undoManager)
    }

    public func conversionNotice(for assets: [LibraryAsset]) -> String {
        let subject = assets.count == 1 ? "The RAW photo goes" : "The RAW photos go"
        return "\(subject) to Recently Deleted, and \(assets.count == 1 ? "stays" : "stay") in the Photos library until deleted from there."
    }

    /// The camera's JPEG of a pair, in the same photo or in one of its own.
    public func hasCameraJPEG(for asset: LibraryAsset) async -> Bool {
        await cameraJPEG(of: asset) != nil
    }

    private func cameraJPEG(of asset: LibraryAsset) async -> PHAssetResource? {
        await original(of: photos(of: asset), as: .jpeg)
    }

    /// The photo and, when the JPEG shot with it is a photo of its own, that one.
    private func photos(of asset: LibraryAsset) -> [String] {
        [asset.id] + (shownSnapshot.pairedIDs[asset.id].map { [$0] } ?? [])
    }

    /// The first original file of that type among these photos.
    private func original(of ids: [String], as type: UTType) async -> PHAssetResource? {
        let assets = ids.compactMap { phAsset(for: $0) }
        // PHAssetResource isn't Sendable: it is handed over once, by the task that read it.
        return await Task.detached {
            let resource = assets.lazy.flatMap { PHAssetResource.assetResources(for: $0) }.first {
                ($0.type == .photo || $0.type == .alternatePhoto) && UTType($0.uniformTypeIdentifier)?.conforms(to: type) == true
            }
            return UncheckedSendable(resource)
        }.value.value
    }

    /// Photos can't change the original of a photo: the JPEG becomes a new photo, in the albums of
    /// the RAW, which goes to Recently Deleted. Undoing swaps the two there, so Photos asks nothing.
    public func convertToJPEG(_ conversions: [JPEGConversion], named actionName: String, undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        let rendered = Dictionary(conversions.map { ($0.asset.id, $0.rendered) }) { first, _ in first }
        return try await replace(conversions.map(\.asset), named: actionName, undoManager: undoManager) { asset, staging in
            let file: ImportedPhoto.File = if let url = rendered[asset.id] ?? nil {
                ImportedPhoto.File(url: url, name: url.lastPathComponent, isRAW: false)
            } else {
                try await self.write(self.cameraJPEG(of: asset), into: staging, isRAW: false)
            }
            return try await (self.photos(of: asset), self.makeCopy(of: asset, from: file))
        }
    }

    public func isRAWPair(_ asset: LibraryAsset) -> Bool {
        asset.isRAW && (asset.pairedAssetID != nil || resourceInfos[asset.id]?.hasJPEGTwin == true)
    }

    public func keepRAWNotice(for assets: [LibraryAsset]) -> String {
        let isOne = assets.count == 1
        if assets.allSatisfy({ $0.pairedAssetID != nil }) {
            return "\(isOne ? "The JPEG goes" : "The JPEGs go") to Recently Deleted, and \(isOne ? "stays" : "stay") in the Photos library until deleted from there."
        }
        return isOne
            ? "A new photo is made from the RAW. The original pair goes to Recently Deleted, and stays in the Photos library until deleted from there."
            : "New photos are made from the RAW files where needed. What they replace goes to Recently Deleted, and stays in the Photos library until deleted from there."
    }

    /// A JPEG that is a photo of its own goes to Recently Deleted. One held in the same photo as the
    /// RAW can't be taken out of it: the RAW becomes a new photo and the pair goes there. Not when
    /// the pair is edited: the edit was made on the JPEG, and would not look the same on the RAW.
    public func keepOnlyRAW(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        try await replace(assets, named: "Keep Only RAW", undoManager: undoManager) { asset, staging in
            if let twin = self.shownSnapshot.pairedIDs[asset.id] {
                return ([twin], nil)
            }
            guard !asset.hasEdit else { throw LibrarySourceError.editingFailed("the edit of this pair was made on its JPEG") }
            let file = try await self.write(self.original(of: [asset.id], as: .rawImage), into: staging, isRAW: true)
            return try await ([asset.id], self.makeCopy(of: asset, from: file))
        }
    }

    /// Replaces photos one after the other, then puts what they replace in Recently Deleted as one
    /// step: `make` gives the photos that go there and the new one, if any, that takes their place.
    private func replace(_ assets: [LibraryAsset], named actionName: String, undoManager: UndoManager?,
                         _ make: @MainActor (LibraryAsset, URL) async throws -> (originals: [String], copy: String?)) async throws -> [LibraryAsset.ID: any Error]
    {
        guard let trash, capabilities.contains(.conversion) else { throw LibrarySourceError.unsupported(.conversion) }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Convert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var failures: [LibraryAsset.ID: any Error] = [:]
        var replacements: [(originals: [String], copy: String?)] = []
        for asset in assets {
            do {
                try await replacements.append(make(asset, staging))
            } catch {
                logger.error("\(actionName, privacy: .public) failed for \(asset.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
                failures[asset.id] = error
            }
        }
        trash.replace(replacements, named: actionName, undoManager: undoManager)
        logger.notice("\(actionName, privacy: .public): \(replacements.count) of \(assets.count) photos")
        await trashChangedAndListed()
        return failures
    }

    /// Writes an original, downloaded from iCloud when needed, for a new photo to be made of it.
    private func write(_ resource: PHAssetResource?, into staging: URL, isRAW: Bool) async throws -> ImportedPhoto.File {
        guard let resource else { throw LibrarySourceError.assetUnavailable }
        let name = Self.fileName(of: resource)
        let url = staging.appendingPathComponent(UUID().uuidString).appendingPathExtension((name as NSString).pathExtension)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
        return ImportedPhoto.File(url: url, name: name, isRAW: isRAW)
    }

    /// A new photo of this file, with what the library holds of `asset`, in its albums.
    private func makeCopy(of asset: LibraryAsset, from file: ImportedPhoto.File) async throws -> String {
        guard let phAsset = phAsset(for: asset.id) else { throw LibrarySourceError.assetUnavailable }
        let assets = phAssets(for: photos(of: asset))
        let albums = await Task.detached { PhotoKitAssetChanges.userAlbums(containing: assets) }.value
        let keywords = await Task.detached { phAsset.extendedMetadata.keywords }.value
        return try await PhotoKitAssetChanges.create(from: ImportedPhoto(files: [file]), intoAlbums: albums, keywords: keywords,
                                                     isFavorite: phAsset.isFavorite, rating: asset.rating,
                                                     date: phAsset.creationDate, location: phAsset.geoCoordinate)
    }

    public func snapshotData(for asset: LibraryAsset) async throws -> Data? {
        try await PhotosSnapshots.shared.data(for: asset.id)
    }

    public func saveSnapshotData(_ data: Data?, for asset: LibraryAsset) async throws {
        try await PhotosSnapshots.shared.write(data, for: asset.id)
    }

    private func perform(_ step: CopyStep) async throws -> CopyStep? {
        switch step {
        case let .duplicate(ids, edits):
            // Photos can only be added to an album of the user's: Favorites is a smart album.
            let albumID = album?.kind == .user ? album?.id : nil
            var copies: [String] = []
            var firstError: (any Error)?
            for id in ids {
                do {
                    let copy = try await PhotoKitAssetChanges.duplicate(id, intoAlbum: albumID, with: edits[id])
                    copies.append(copy)
                    await PhotosSnapshots.shared.copy(from: id, to: copy)
                } catch {
                    firstError = firstError ?? error
                }
            }
            if copies.isEmpty, let firstError {
                throw firstError
            }
            return copies.isEmpty ? nil : .deleteCopies(copies, originals: ids, edits: edits)
        case let .deleteCopies(copies, originals, edits):
            guard try await PhotoKitAssetChanges.delete(copies) else { return nil }
            for copy in copies {
                try? await PhotosSnapshots.shared.write(nil, for: copy)
            }
            return .duplicate(originals, edits: edits)
        case let .deleteImported(ids):
            _ = try await PhotoKitAssetChanges.delete(ids)
            return nil
        }
    }

    // MARK: - Importing

    /// What an import hands the files of each photo to, to make a photo of the library of them,
    /// added to an album of the user's when one is named (`ImportDestination.library`).
    public nonisolated func importer(intoAlbum albumID: String?, keywords: [String] = []) -> @Sendable (ImportedPhoto) async throws -> String {
        { photo in try await PhotoKitAssetChanges.create(from: photo, intoAlbums: albumID.map { [$0] } ?? [], keywords: keywords) }
    }

    /// Makes photos of image files from elsewhere (a drop from the Finder or another app), in the
    /// album shown when it is one of the user's, as favorites in Favorites, else in the library; the
    /// folder path means nothing here. A RAW and the JPEG of the same name become one photo
    /// (`DroppedPhotos`), and the files dropped stay where they are. Undoing deletes the photos made,
    /// which Photos asks the user about. Unlike an import from a card, a photo already in the
    /// library is made again: nothing tells a file dropped was imported before.
    @discardableResult
    public func add(_ files: [URL], toFolder _: String, undoManager: UndoManager?) async throws -> Int {
        guard !listsTrash else { throw LibrarySourceError.unsupported(.adding) }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Add-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let photos: [ImportedPhoto]
        do {
            photos = try await Task.detached(priority: .userInitiated) { try DroppedPhotos.photos(from: files, staging: staging) }.value
        } catch {
            throw LibrarySourceError.addingFailed(error.localizedDescription)
        }
        guard !photos.isEmpty else { return 0 }
        let albumID = album?.kind == .user ? album?.id : nil
        let isFavorite = album?.kind == .favorites
        var ids: [String] = []
        var firstError: (any Error)?
        for photo in photos {
            do {
                try await ids.append(PhotoKitAssetChanges.create(from: photo, intoAlbums: albumID.map { [$0] } ?? [], isFavorite: isFavorite))
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError, ids.isEmpty {
            throw LibrarySourceError.addingFailed(firstError.localizedDescription)
        }
        logger.notice("Added \(ids.count) of \(photos.count) photos dropped to \(self.displayName, privacy: .public)")
        copySteps.register(.deleteImported(ids), named: ids.count == 1 ? "Add Photo" : "Add Photos", with: undoManager)
        return ids.count
    }

    /// Each photo's files are written by `source` into a folder of the app's first, then made into a
    /// photo here (a RAW and its JPEG as one, `DroppedPhotos`), in the album shown when it is one of
    /// the user's, as a favorite in Favorites, with its favorite, rating, keywords, date and place.
    /// A Qaama edit doesn't follow: Photos would need it rendered. Undoing deletes the photos made,
    /// which Photos asks about.
    @discardableResult
    public func copy(_ assets: [LibraryAsset], from source: any LibrarySource, toFolder _: String, undoManager: UndoManager?) async throws -> Int {
        guard !listsTrash else { throw LibrarySourceError.unsupported(.adding) }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Copy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let albumID = album?.kind == .user ? album?.id : nil
        let intoFavorites = album?.kind == .favorites
        let clock = ContinuousClock()
        let start = clock.now
        var ids: [String] = []
        var firstError: (any Error)?
        for asset in assets {
            do {
                let directory = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let files = try await source.writeOriginalFiles(of: asset, into: directory)
                let photos = try await Task.detached(priority: .userInitiated) {
                    try DroppedPhotos.photos(from: files, staging: directory.appendingPathComponent("Photos", isDirectory: true))
                }.value
                let keywords = await source.keywords(for: asset)
                let date = source.captureDate(for: asset), location = source.location(for: asset)
                for photo in photos {
                    try await ids.append(PhotoKitAssetChanges.create(from: photo, intoAlbums: albumID.map { [$0] } ?? [], keywords: keywords,
                                                                     isFavorite: asset.isFavorite || intoFavorites, rating: asset.rating,
                                                                     date: date, location: location))
                }
            } catch {
                logger.error("Copying \(asset.id, privacy: .public) into Photos failed: \(error.localizedDescription, privacy: .public)")
                firstError = firstError ?? error
            }
        }
        if let firstError, ids.isEmpty {
            throw LibrarySourceError.addingFailed(firstError.localizedDescription)
        }
        logger.notice("Copied \(ids.count) of \(assets.count) photos from \(source.displayName, privacy: .public) into \(self.displayName, privacy: .public) in \((clock.now - start).formatted(.units(allowed: [.seconds, .milliseconds])), privacy: .public)")
        guard !ids.isEmpty else { return 0 }
        copySteps.register(.deleteImported(ids), named: ids.count == 1 ? "Copy Photo" : "Copy Photos", with: undoManager)
        return ids.count
    }

    /// Qaama's adjustment data, asked of Photos without keeping the editing input; the original
    /// comes down from iCloud if it isn't on the disk.
    public func recipeData(for asset: LibraryAsset) async -> Data? {
        guard let phAsset = phAsset(for: asset.id) else { return nil }
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = true
        options.canHandleAdjustmentData = { @Sendable data in data.formatIdentifier == EditingFormat.identifier }
        return await withCheckedContinuation { continuation in
            phAsset.requestContentEditingInput(with: options) { @Sendable input, _ in
                let data = input?.adjustmentData
                continuation.resume(returning: data?.formatIdentifier == EditingFormat.identifier ? data?.data : nil)
            }
        }
    }

    /// Registers the undo of an import that made these photos: undoing deletes them, which Photos
    /// asks the user about, and can't be redone.
    public func registerImport(of ids: [String], undoManager: UndoManager?) {
        guard !ids.isEmpty else { return }
        copySteps.register(.deleteImported(ids), named: ids.count == 1 ? "Import Photo" : "Import Photos", with: undoManager)
    }

    /// These photos, each RAW followed by the JPEG shot with it when that twin is a photo of its own
    /// that the listing hides: a pair shown as one photo is deleted or copied as one.
    private func withHiddenTwins(_ ids: [String]) -> [String] {
        guard !query.includesPairedJPEGs else { return ids }
        var seen = Set(ids)
        return ids.flatMap { id in
            guard let twin = shownSnapshot.pairedIDs[id], shownSnapshot.twinIDs.contains(twin),
                  seen.insert(twin).inserted else { return [id] }
            return [id, twin]
        }
    }

    // MARK: - Private

    private func handle(_ change: PHChange) {
        // A folder's listing names its photos: one added to one of its albums is only told by the album.
        if let folderMembers, folderMembers.areChanged(by: change) {
            self.folderMembers = nil
            logger.notice("Photos or albums of folder moved: listing again")
            refetch(showingFirstRows: false)
        }
        guard let fetchResult, let details = change.changeDetails(for: fetchResult) else { return }
        // Nothing is materialized up front, so applying a change is just swapping the fetch result;
        // changed assets are dropped from the cache and re-read on their next access.
        for changed in details.changedObjects {
            materialized[changed.localIdentifier] = nil
            resourceInfos[changed.localIdentifier] = nil
        }
        for removed in details.removedObjects {
            materialized[removed.localIdentifier] = nil
        }
        let timelineIsOutdated = outdatesTimeline(details)
        // Modification dates move with any change; capture dates with the ones the timeline cares about.
        if timelineIsOutdated || query.sort != .captureDate {
            listingDatesCache = nil
        }
        if !details.hasIncrementalChanges || !details.insertedObjects.isEmpty || !details.removedObjects.isEmpty {
            membershipVersion += 1
        }
        apply(fetchResult: details.fetchResultAfterChanges)
        if timelineIsOutdated {
            // The months in place stay until the new ones are read: a few rows off for a moment.
            rebuildTimeline(showingFirstRows: false)
        }
        if !details.removedObjects.isEmpty {
            forgetMissingTrash()
        }
        logger.notice("Applied library change (\(details.insertedObjects.count) inserted, \(details.removedObjects.count) removed, \(details.changedObjects.count) changed)")
    }

    /// What PhotoKit accepts natively isn't documented for ratings and keywords; an unsupported predicate
    /// raises an Objective-C exception, so each candidate is tried once behind a catcher.
    private func probeNativeQueries() {
        func accepts(_ configure: (PHFetchOptions) -> Void) -> Bool {
            let options = PHFetchOptions()
            options.fetchLimit = 1
            configure(options)
            var count = -1
            let exception = QAACatchException { count = PHAsset.fetchAssets(with: options).count }
            return exception == nil && count >= 0
        }
        var supported: Set<QueryCapability> = [.favorite, .captureDates, .mediaKind]
        if accepts({ $0.predicate = NSPredicate(format: "rating >= %d", 1) }) {
            supported.insert(.rating)
        }
        if accepts({ $0.sortDescriptors = [NSSortDescriptor(key: "rating", ascending: false)] }) {
            supported.insert(.sortByRating)
        }
        // The predicates `PhotosFetchPredicate` writes for a size, each tried as it is written.
        for (capability, measure) in [(QueryCapability.pixelSize, PixelSizeFilter.Measure.longEdge), (.megapixels, .megapixels)] {
            let condition = PixelSizeFilter(measure, .atLeast, 1).condition(width: "pixelWidth", height: "pixelHeight", placeholder: "%f")
            if accepts({ $0.predicate = NSPredicate(format: condition.format, argumentArray: condition.arguments) }) {
                supported.insert(capability)
            }
        }
        // The orientation compares two keys, which a PhotoKit predicate may refuse as it does their product.
        if accepts({ $0.predicate = NSPredicate(format: OrientationFilter.portrait.condition(width: "pixelWidth", height: "pixelHeight")) }) {
            supported.insert(.orientation)
        }
        nativeCapabilities = supported
        logger.notice("""
        PhotoKit native queries: rating filter \(supported.contains(.rating)), rating sort \(supported.contains(.sortByRating)), \
        edges \(supported.contains(.pixelSize)), megapixels \(supported.contains(.megapixels)), \
        orientation \(supported.contains(.orientation))
        """)
    }

    // MARK: - Search and index changes

    /// What the current query asks the index; empty without an index, which leaves search and the
    /// place filter unsupported.
    private var lookup: IndexLookup {
        guard index != nil else { return IndexLookup() }
        // RAW alone is the library's own RAW set, complete before the index is (`PhotosFetchPredicate`).
        let fileTypes = query.filters.fileTypes == [.raw] ? nil : query.filters.fileTypes
        // What PhotoKit takes natively stays with it (`PhotosFetchPredicate`); the index has the rest.
        let pixelSize = query.filters.pixelSize.flatMap { nativeCapabilities.contains($0.measure == .megapixels ? .megapixels : .pixelSize) ? nil : $0 }
        let orientation = nativeCapabilities.contains(.orientation) ? nil : query.filters.orientation
        return IndexLookup(text: query.searchText.trimmingCharacters(in: .whitespaces), place: query.filters.place, edits: query.filters.edits,
                           keywords: query.keywordScope, fileTypes: fileTypes, pairsShowAsOne: fileTypes == nil || !query.includesPairedJPEGs,
                           pixelSize: pixelSize, orientation: orientation)
    }

    private func queryChanged() {
        let lookup = lookup
        if lookup == found?.lookup ?? IndexLookup() {
            searchTask?.cancel()
            refetch()
        } else if lookup.isEmpty {
            searchTask?.cancel()
            found = nil
            refetch()
        } else {
            runSearch(after: Self.typingDelay)
        }
    }

    /// Asks the index for the assets matching the search text and the place, then lists them, both off
    /// the main actor so typing stays fluid. The listing in place stays until the answer is there.
    private func runSearch(after delay: Duration = .zero) {
        searchTask?.cancel()
        let lookup = lookup
        guard let index, !lookup.isEmpty else { return }
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            do {
                let clock = ContinuousClock()
                let start = clock.now
                let matches = try await lookup.run(on: index) ?? []
                guard let self, !Task.isCancelled else { return }
                // An index pass that changed nothing for this search isn't worth a new listing.
                if let found, found.lookup == lookup, found.matches == matches, index.snapshot == listedSnapshot {
                    return
                }
                let asked = clock.now
                // Before listing: a refetch started while PhotoKit lists (a deletion) lists these matches.
                found = (lookup, matches)
                let (listing, ticket) = startListing(indexMatches: matches)
                let result = await Self.fetch(listing)
                // The query moved on while PhotoKit was listing: a newer search or refetch takes over.
                guard !Task.isCancelled, listingGate.admits(ticket) else { return }
                apply(result, for: listing)
                logger.notice("Search: \(matches.count) matches in \((asked - start).formatted(.units(allowed: [.milliseconds])), privacy: .public), \(self.assets.count) photos listed in \((clock.now - asked).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            } catch {
                self?.logger.error("Search failed: \(error.localizedDescription, privacy: .public)")
                // Nothing else is coming for this query: the photos in place stay.
                if let self, !Task.isCancelled {
                    listedQuery = query
                }
            }
        }
    }

    /// Refetches when the index learns something the current listing was built without: the RAW set
    /// changed, a pass found RAW + JPEG pairs, or names and keywords being searched were read.
    private func followIndex() {
        guard let index else { return }
        withObservationTracking {
            _ = index.snapshot
            _ = index.contentVersion
        } onChange: { [weak self] in
            Task { @MainActor in self?.indexChanged() }
        }
    }

    private func indexChanged() {
        if let index, fetchResult != nil {
            if found != nil {
                runSearch()
            } else if index.snapshot != listedSnapshot {
                // The listing in place, a few photos apart (a RAW found, a pair): its months stay
                // until the new ones are read. Shown without them for a moment, 73,000 rows in one
                // section, the grid a few hundred rows from the end laid them all out to find its
                // place (see docs/PLAN.md, 2026-12-10).
                refetch(showingFirstRows: false)
            }
        }
        followIndex()
    }

    // MARK: - Deleted photos

    /// Lists again when photos are deleted in Qaama or restored, from this source or another.
    private func followTrash() {
        guard let trash else { return }
        withObservationTracking {
            _ = trash.version
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.trashChanged()
                self?.followTrash()
            }
        }
    }

    /// A few photos came or went among those in place: the months stay until the new ones are read,
    /// as for a change of the library, so the grid stays where it is.
    private func trashChanged() {
        guard let trash, fetchResult != nil, trash.version != requestedTrashVersion else { return }
        refetch(showingFirstRows: false)
    }

    /// `trashChanged`, waiting for the listing: after a deletion or a restore, the caller acts on it next.
    private func trashChangedAndListed() async {
        guard let trash, fetchResult != nil, trash.version != requestedTrashVersion else { return }
        await relist(showingFirstRows: false)
    }

    /// Drops from the trash the photos that left the Photos library: deleted in Photos, or from
    /// its own Recently Deleted after thirty days. Asked by the source that lists the trash, when
    /// it loads and when the library loses photos. With a limited access, a photo PhotoKit doesn't
    /// hand over may well exist: nothing is dropped.
    private func forgetMissingTrash() {
        guard listsTrash, let trash, access == .authorized, !trash.ids.isEmpty else { return }
        let ids = Array(trash.ids)
        Task { [logger] in
            let existing = await Task.detached(priority: .utility) {
                Set(PhotoKitIndexLibrary.identifiers(of: PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)))
            }.value
            let missing = ids.filter { !existing.contains($0) }
            guard !missing.isEmpty else { return }
            logger.notice("Forgot \(missing.count) deleted photos that left the Photos library")
            trash.forget(missing)
        }
    }

    // MARK: - Listing

    /// The current query, index answers, search results and deleted photos, frozen for one fetch.
    private func listing(indexMatches: [String]?) -> PhotosListing {
        PhotosListing(query: query, native: nativeCapabilities, index: index?.snapshot, indexMatches: indexMatches, albumID: album?.id, folderID: folder?.id,
                      trash: trash?.ids ?? [], trashVersion: trash?.version ?? 0, listsTrash: listsTrash)
    }

    /// `showingFirstRows` as for `rebuildTimeline`: false when the listing is the one in place,
    /// a few photos apart. The listing in place stays until the new one is there.
    private func refetch(showingFirstRows: Bool = true) {
        Task { [weak self] in
            await self?.relist(showingFirstRows: showingFirstRows)
        }
    }

    /// Lists again with the current query, index answers and trash, and applies the answer unless a
    /// newer listing was started meanwhile.
    private func relist(showingFirstRows: Bool) async {
        let clock = ContinuousClock()
        let start = clock.now
        let (listing, ticket) = startListing(indexMatches: found?.matches)
        let result = await Self.fetch(listing)
        guard listingGate.admits(ticket) else {
            logger.debug("Dropped a refetch a newer listing outdated")
            return
        }
        apply(result, for: listing, showingFirstRows: showingFirstRows)
        logger.notice("Refetched \(self.assets.count) photos off the main actor in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
    }

    /// The listing for the current state, and its ticket: starting it outdates every listing under way.
    private func startListing(indexMatches: [String]?) -> (PhotosListing, Int) {
        let listing = listing(indexMatches: indexMatches)
        requestedTrashVersion = listing.trashVersion
        return (listing, listingGate.issue())
    }

    /// PhotoKit lists off the main actor: a search or a place makes it slow (see `PhotosListing`), and
    /// so does leaving out the deleted photos or the JPEG twins (`NOT IN`, 80 ms measured).
    private nonisolated static func fetch(_ listing: PhotosListing) async -> (assets: PHFetchResult<PHAsset>, members: PhotosFolderMembers?) {
        await Task.detached(priority: .userInitiated) { listing.fetchScoped() }.value
    }

    /// Lists again what moved while the first listing was under way: until it is in place, a change of
    /// the query, the index or the trash lists nothing.
    private func catchUp(after listing: PhotosListing) {
        let snapshot = index?.snapshot ?? PhotosIndexSnapshot()
        if query != listing.query {
            queryChanged()
        } else if snapshot != listedSnapshot, found != nil {
            runSearch()
        } else if snapshot != listedSnapshot || (trash?.version ?? 0) != listedTrashVersion {
            refetch()
        }
    }

    private func apply(_ fetched: (assets: PHFetchResult<PHAsset>, members: PhotosFolderMembers?), for listing: PhotosListing,
                       showingFirstRows: Bool = true)
    {
        let result = fetched.assets
        folderMembers = fetched.members
        if let members = fetched.members {
            logger.notice("Folder of albums: \(members.albums.count) albums in \(members.collections.count) folders, \(members.assetIDs.count) photos")
        }
        if listedQuery != listing.query {
            listedQuery = listing.query
        }
        listedSnapshot = listing.index ?? PhotosIndexSnapshot()
        shownSnapshot = listedSnapshot.parted(by: listing.trash)
        listedTrashVersion = listing.trashVersion
        listingDatesCache = nil
        membershipVersion += 1
        apply(fetchResult: result)
        rebuildTimeline(showingFirstRows: showingFirstRows)
    }

    // MARK: - Timeline

    /// Reads the dates of the listing again, off the main actor (a second or two for a large library),
    /// and publishes its months when done. With `showingFirstRows`, for a listing that has nothing to
    /// do with the previous one, the months of the first rows are read at once and replace the timeline
    /// in place; the grid then keeps its top rows as they are when the rest arrives.
    private func rebuildTimeline(showingFirstRows: Bool) {
        timelineTask?.cancel()
        timelineTask = nil
        timelineGeneration += 1
        guard query.sort == .captureDate, let fetchResult else {
            timeline = nil
            return
        }
        let clock = ContinuousClock()
        let start = clock.now
        if showingFirstRows {
            let first = PhotosTimeline.firstRows(of: fetchResult)
            timeline = first
            // A short listing (an album, a search) is read whole already.
            if first.isComplete {
                return
            }
        }
        let firstRows = clock.now - start
        let generation = timelineGeneration
        // PhotoKit documents fetch results as safe to read from any thread; this one is only read there.
        let result = UncheckedSendable(fetchResult)
        timelineTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let complete = PhotosTimeline.complete(for: result.value) else { return }
            await self?.publish(complete, generation: generation, firstRows: firstRows, total: clock.now - start)
        }
    }

    private func publish(_ complete: DateTimeline, generation: Int, firstRows: Duration, total: Duration) {
        guard generation == timelineGeneration else { return }
        timelineTask = nil
        if complete != timeline {
            timeline = complete
        }
        logger.notice("Timeline: \(complete.sections.count) months of \(complete.count) photos in \(total.formatted(.units(allowed: [.milliseconds])), privacy: .public) (first rows in \(firstRows.formatted(.units(allowed: [.milliseconds])), privacy: .public))")
    }

    /// Whether a change of the library moved photos between months or rows. Photos reports changes
    /// every second or two while it analyzes or syncs; most touch neither the rows nor the dates, and
    /// reading 74,000 dates again for each would never end.
    private func outdatesTimeline(_ details: PHFetchResultChangeDetails<PHAsset>) -> Bool {
        guard query.sort == .captureDate else { return false }
        guard details.hasIncrementalChanges else { return true }
        if !details.insertedObjects.isEmpty || !details.removedObjects.isEmpty || details.hasMoves {
            return true
        }
        // Same rows. A reading in progress stays valid for them; once done, a date corrected without
        // moving its photo past another may still have left its month.
        guard timelineTask == nil, let timeline, timeline.isComplete, let rows = details.changedIndexes else { return false }
        for (row, asset) in zip(rows, details.changedObjects) {
            let month = asset.creationDate.map { YearMonth($0) }
            if timeline.section(containing: row)?.month != month {
                return true
            }
        }
        return false
    }

    /// Counts the videos of a listing, unless another listing replaced it meanwhile.
    private func countVideos(in result: PHFetchResult<PHAsset>) {
        guard query.filters.mediaKind != .photos, result.count > 0 else {
            videoCount = 0
            return
        }
        let version = libraryVersion
        // PhotoKit documents fetch results as safe to read from any thread; this one is only read there.
        let listed = UncheckedSendable(result)
        Task.detached(priority: .utility) { [weak self] in
            let count = listed.value.countOfAssets(with: .video)
            await self?.publish(videoCount: count, ofVersion: version)
        }
    }

    private func publish(videoCount count: Int, ofVersion version: Int) {
        guard version == libraryVersion, count != videoCount else { return }
        videoCount = count
    }

    /// Exposes the fetch result as a lazy collection: a row is built only when the grid asks for it.
    private func apply(fetchResult result: PHFetchResult<PHAsset>) {
        fetchResult = result
        libraryVersion += 1
        // Indices moved: forget the warm window; the next visible tile rebuilds it.
        imageManager.stopCachingImagesForAllAssets()
        prefetched = 0 ..< 0
        // The row closure must stay free of side effects: SwiftUI may walk the whole collection.
        let snapshot = shownSnapshot
        countVideos(in: result)
        assets = AssetCollection(count: result.count) { index in
            Self.makeAsset(result.object(at: index), snapshot)
        }
    }

    public func wholeLibrary(of _: LibraryAsset) -> LibrarySelection? {
        listsTrash ? nil : .photos
    }

    public func asset(id: LibraryAsset.ID) -> LibraryAsset? {
        // Register the caller's dependency on the library: the cache below is not observed.
        _ = libraryVersion
        return phAsset(for: id).map { Self.makeAsset($0, shownSnapshot) }
    }

    /// Asks the fetch result itself: no need to materialize every row of a large library.
    public func index(of id: LibraryAsset.ID) -> Int? {
        guard let fetchResult, let asset = phAsset(for: id) else { return nil }
        let index = fetchResult.index(of: asset)
        return index == NSNotFound ? nil : index
    }

    /// One PhotoKit fetch for every identifier not looked up yet, rather than one each (a few ms
    /// apiece, on the main actor): a command on a selection of thousands of photos resolves it here.
    public func unorderedAssets(withIDs ids: some Collection<LibraryAsset.ID>) -> [LibraryAsset] {
        // Register the caller's dependency on the library: the cache below is not observed.
        _ = libraryVersion
        let found = phAssets(for: ids)
        let snapshot = shownSnapshot
        return found.map { Self.makeAsset($0, snapshot) }
    }

    /// The PHAssets behind identifiers, in their order and each once; unknown ones are left out. Those
    /// no earlier lookup cached are fetched in a single request.
    private func phAssets(for ids: some Collection<LibraryAsset.ID>) -> [PHAsset] {
        let clock = ContinuousClock()
        let start = clock.now
        var fetchedCount = 0
        let found = BatchLookup.resolve(ids, cache: &materialized) { missing in
            fetchedCount = missing.count
            var fetched: [String: PHAsset] = [:]
            PhotosFetchEnumeration.forEachAsset(in: PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil)) {
                fetched[$0.localIdentifier] = $0
            }
            return fetched
        }
        if fetchedCount > 0 {
            logger.notice("Looked up \(ids.count) photos, \(fetchedCount) fetched at once, in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        }
        return found
    }

    /// The PHAsset behind an identifier: from an earlier lookup (the thumbnail of a row shown, a
    /// command on the selection), or fetched on its own (a few ms).
    private func phAsset(for id: String) -> PHAsset? {
        if let cached = materialized[id] {
            return cached
        }
        guard let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        materialized[id] = fetched
        return fetched
    }

    private static func makeAsset(_ asset: PHAsset, _ snapshot: PhotosIndexSnapshot) -> LibraryAsset {
        var made = makePhoto(asset, snapshot)
        if asset.mediaType == .video {
            made.isVideo = true
            made.duration = asset.duration
        }
        return made
    }

    private static func makePhoto(_ asset: PHAsset, _ snapshot: PhotosIndexSnapshot) -> LibraryAsset {
        LibraryAsset(
            id: asset.localIdentifier,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            creationDate: asset.creationDate,
            isFavorite: asset.isFavorite,
            rating: asset.rating.rawValue,
            modificationDate: asset.modificationDate,
            hasEdit: asset.hasAdjustments,
            isRAW: snapshot.rawIDs.contains(asset.localIdentifier),
            pairedAssetID: snapshot.pairedIDs[asset.localIdentifier],
            location: asset.geoCoordinate
        )
    }

    private func requestImage(for asset: LibraryAsset, targetSize: CGSize, contentMode: PHImageContentMode) async -> CGImage? {
        guard let phAsset = phAsset(for: asset.id) else { return nil }
        let options = Self.requestOptions()
        let manager = imageManager
        let requestID = OSAllocatedUnfairLock<PHImageRequestID?>(initialState: nil)
        // Cancelling the task cancels the request: a tile scrolled away no longer has its high-quality
        // image made, iCloud download included, ahead of the tiles coming on screen.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Delivered on an arbitrary queue: the handler must stay out of the main-actor isolation this module defaults to.
                let id = manager.requestImage(for: phAsset, targetSize: targetSize, contentMode: contentMode, options: options) { @Sendable image, info in
                    // In high-quality delivery mode PhotoKit calls this block once, cancelled or not.
                    if let cancelled = info?[PHImageCancelledKey] as? Bool, cancelled {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: image?.asCGImage)
                }
                requestID.withLock { $0 = id }
                // Cancelled before the request had an identifier to cancel.
                if Task.isCancelled {
                    manager.cancelImageRequest(id)
                }
            }
        } onCancel: {
            if let id = requestID.withLock({ $0 }) {
                manager.cancelImageRequest(id)
            }
        }
    }

    private static func requestOptions() -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return options
    }
}

private nonisolated extension ThumbnailFit {
    var contentMode: PHImageContentMode {
        switch self {
        case .fill: .aspectFill
        case .fit: .aspectFit
        }
    }
}

nonisolated extension AssetResourceInfo {
    /// Reads what stands behind a Photos asset from its resources: the original and its alternate (the
    /// other half of a RAW + JPEG pair); renders and adjustment data don't count.
    init(resources: [PHAssetResource]) {
        let photos = resources.filter { $0.type == .photo || $0.type == .alternatePhoto }
        let raw = photos.contains { UTType($0.uniformTypeIdentifier)?.conforms(to: .rawImage) == true }
        let other = photos.contains { UTType($0.uniformTypeIdentifier)?.conforms(to: .rawImage) == false }
        let name = (photos.first { $0.type == .photo } ?? photos.first)?.filename
        self.init(isRAW: raw, hasJPEGTwin: raw && other, originalFileName: name)
    }

    /// A RAW whose JPEG twin is a separate photo has no alternate resource, but it is still a pair.
    func pairing(with asset: LibraryAsset) -> AssetResourceInfo {
        var info = self
        if isRAW, asset.pairedAssetID != nil {
            info.hasJPEGTwin = true
        }
        return info
    }
}

// MARK: - Keywords of photos not listed

/// PhotoKit can't look photos up by keyword: the index finds those given one, and their keywords are
/// read from Photos itself, so a keyword put under another is written whatever this source lists.
extension PhotosLibrarySource: KeywordRewriting {
    public var keywordLibraryID: String {
        "photos"
    }

    public func photosGiven(_ keywords: Set<String>) async throws -> [String: [String]] {
        guard let index else { return [:] }
        return try await self.keywords(ofPhotos: index.search("", keywords: keywords) ?? [])
    }

    public func keywords(ofPhotos ids: [String]) async throws -> [String: [String]] {
        let assets = phAssets(for: ids)
        let keywords = await Task.detached { assets.map { ($0.localIdentifier, $0.extendedMetadata.keywords) } }.value
        return Dictionary(keywords) { first, _ in first }
    }

    public func writeKeywords(_ keywords: [String: [String]]) async -> [String: any Error] {
        let ids = Array(keywords.keys)
        let found = Dictionary(phAssets(for: ids).map { ($0.localIdentifier, $0) }) { first, _ in first }
        var failures: [String: any Error] = [:]
        var requests: [(index: Int, asset: PHAsset, wanted: [String])] = []
        for (index, id) in ids.enumerated() {
            guard let asset = found[id], let wanted = keywords[id] else {
                failures[id] = LibrarySourceError.assetUnavailable
                continue
            }
            requests.append((index, asset, wanted))
        }
        for (index, error) in await perform(Self.keywordEdits(requests)) {
            failures[ids[index]] = error
        }
        logger.notice("Rewrote the keywords of \(requests.count - failures.count) photos, \(failures.count) failed")
        return failures
    }
}
