import AVFoundation
import CoreGraphics
import Foundation
import ImageIOKit
import Observation
import OSLog

/// "Folder on disk" source, backed by the catalog: the grid shows catalog items and follows their
/// changes, while the indexers refresh the catalog from the folder in the background.
///
/// Holds the security-scoped access to the folder for as long as it lives. Decisions (rating, flag,
/// keywords, recipe) are written to the sidecar first, then mirrored into the catalog. Deleting a
/// photo moves its file and its sidecar to the Trash, duplicating one copies them, moving one to
/// another folder of the library takes them there: the catalog follows what the folder then holds.
@Observable
public final class FolderLibrarySource: LibrarySource, Identifiable {
    public let id: UUID
    public let folderURL: URL
    public let displayName: String
    public private(set) var assets: AssetCollection = .empty
    /// The months of `assets`, when they are sorted by capture date. Photos whose header has no date
    /// (or isn't read yet) are listed last, as the section without a date.
    public private(set) var timeline: DateTimeline?
    public private(set) var videoCount = 0
    /// Duration of the listing phase of the last scan.
    /// True once the catalog has delivered the items (even if a scan is still running).
    public private(set) var isLoaded = false
    public private(set) var isScanning = false
    /// Directory tree of the folder, refreshed after each scan.
    public private(set) var subfolders: [FolderNode] = []
    /// Message to show when the folder could not be listed.
    public private(set) var loadError: String?
    /// The last subfolder renamed, undos and redos included, for what names it by its path (the
    /// sidebar's selection and open rows) to follow.
    public private(set) var lastFolderRename: FolderRename?

    public var capabilities: Set<LibraryCapability> {
        [.favorite, .rating, .flag, .keywords, .captureDate, .location, .originalLocation, .deletion, .duplication, .conversion, .moving, .adding, .editing]
    }

    public var queryCapabilities: Set<QueryCapability> {
        [.sortByRating, .sortByFileName, .favorite, .rating, .flag, .edited, .fileType, .cameraSettings, .pairedJPEGs, .captureDates, .place, .pixelSize, .megapixels, .orientation, .mediaKind, .search]
    }

    /// Sorting and filtering, answered by the catalog; changing it restarts the observation. A group
    /// picked on the map (`onlyAssetIDs`) is cut out of what the catalog already delivered instead.
    /// The query the photos in place were listed for.
    private var listedQuery = LibraryQuery.default

    public var isApplyingQuery: Bool {
        listedQuery != query
    }

    public var query = LibraryQuery.default {
        didSet {
            guard query != oldValue, observation != nil else { return }
            if query.catalogQuery == oldValue.catalogQuery {
                apply(delivered)
            } else {
                startObservation()
            }
        }
    }

    /// The header of every photo is in the catalog, position included.
    public var hasPlaces: Bool {
        true
    }

    /// Bumped when the positions of the listing change: files came or went, headers were read.
    public private(set) var placesVersion = 0

    /// The dates the catalog sorted by: a photo without a capture date has none here, and comes last,
    /// though the grid shows it under its file's date.
    public func listingDates() async -> [Date?] {
        listedDates
    }

    /// Already in memory: the catalog's answer for the query, the map's group left aside.
    public func locatedAssets() async -> [LocatedAsset] {
        placed
    }

    /// Every camera and lens the catalog read in the folder's headers, whatever the query.
    public func cameraChoices() async -> CameraChoices {
        do {
            return try await store.cameraChoices(inFolder: folder.id)
        } catch {
            logger.error("Couldn't read the cameras and lenses: \(error.localizedDescription, privacy: .public)")
            return CameraChoices()
        }
    }

    /// Rebuilds the preview of an edited photo when the cache has none. Set by the catalog.
    public var previewRenderer: PreviewRenderer?

    private let folder: CatalogFolder
    /// The folder as the catalog and the list of folders added (`FolderList`) keep it.
    public var catalogFolder: CatalogFolder {
        folder
    }

    private let scans: Bool
    private let store: CatalogStore
    private let previewCache: PreviewCache
    private let trash: FileTrash
    private let hasSecurityScope: Bool
    /// The changes to the folder's files in flight (deletions, copies) and their undos.
    @ObservationIgnored private lazy var fileSteps = UndoableSteps<FileStep>(category: "FolderLibrarySource") { [weak self] step in
        guard let self else { throw LibrarySourceError.assetUnavailable }
        return try await perform(step)
    }

    /// What the catalog last delivered for the query, whatever group of the map `assets` is cut down to.
    @ObservationIgnored private var delivered: [CatalogItem] = []
    /// The date each row of `assets` is listed by.
    @ObservationIgnored private var listedDates: [Date?] = []
    /// Those of `delivered` that have a position, for the map.
    @ObservationIgnored private var placed: [LocatedAsset] = []
    /// Every delivered item, so a photo outside the map's group can still be looked up (its thumbnail
    /// stands for a group on the map).
    private var itemsByID: [UUID: CatalogItem] = [:]
    /// Row of each item in `assets`, so finding a photo's place doesn't scan the folder.
    private var rowsByID: [UUID: Int] = [:]
    private var observation: Task<Void, Never>?
    private var scan: Task<Void, Never>?
    private var watcher: FolderWatcher?
    /// A scan requested while one was running: run again when it ends, the folder changed meanwhile.
    private var rescanRequested = false
    /// Items recently shown on screen, read first by the metadata phase.
    private var prioritized: Set<UUID> = []
    private var previewsInProgress: Set<LibraryAsset.ID> = []
    /// Sidecar writes one after the other, shared with the views of this folder (`makeView()`).
    @ObservationIgnored private var sidecarWrites = SerialAccess()
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "FolderLibrarySource")

    /// With `scans` false the source only follows the catalog: for a second view of a folder (the
    /// map of every library), whose first one already lists the folder, reads its headers and
    /// watches it. `trash` is where deleted files go: the system's, but for tests.
    public init(folder: CatalogFolder, url: URL, store: CatalogStore, previewCache: PreviewCache = PreviewCache(), scans: Bool = true,
                trash: FileTrash = .system)
    {
        id = folder.id
        self.scans = scans
        self.folder = folder
        folderURL = url
        displayName = folder.displayName
        self.store = store
        self.previewCache = previewCache
        self.trash = trash
        hasSecurityScope = url.startAccessingSecurityScopedResource()
    }

    /// Another view of this folder, with a query of its own, that follows the catalog without
    /// scanning: this source does that. For what lists the folder its own way (the map of every
    /// library, a filter preset).
    public func makeView() -> FolderLibrarySource {
        let view = FolderLibrarySource(folder: folder, url: folderURL, store: store, previewCache: previewCache, scans: false, trash: trash)
        view.previewRenderer = previewRenderer
        view.sidecarWrites = sidecarWrites
        return view
    }

    isolated deinit {
        watcher?.stop()
        observation?.cancel()
        scan?.cancel()
        if hasSecurityScope {
            folderURL.stopAccessingSecurityScopedResource()
        }
    }

    /// The subdirectory the photos listed are those of. Behind `query.folderPath` for a moment
    /// after it changes: the listing of the subdirectory left stays until the catalog answers.
    public private(set) var listedFolderPath: String?

    // MARK: - Loading

    /// Starts following the catalog, then scans the folder. Returns once the catalog delivered its items.
    public func load() async {
        guard observation == nil else { return }
        startObservation()
        while !isLoaded, let observation, !observation.isCancelled {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        guard scans else { return }
        rescan()
        // From now on the Finder drives rescans: additions, removals, renames and sidecar edits.
        watcher = FolderWatcher(url: folderURL) { [weak self] in
            Task { @MainActor in self?.rescan() }
        }
    }

    private func startObservation() {
        observation?.cancel()
        let stream = store.observeItems(inFolder: id, query: query.catalogQuery)
        let path = query.folderPath
        observation = Task { [weak self] in
            do {
                for try await items in stream {
                    guard let query = self?.query else { return }
                    let listing = await FolderDelivery.make(items, query: query)
                    // A query of the catalog changed meanwhile: its own observation answers.
                    guard let self, !Task.isCancelled else { return }
                    apply(listing)
                    if listedFolderPath != path {
                        listedFolderPath = path
                    }
                    isLoaded = true
                }
            } catch {
                self?.logger.error("Catalog observation ended: \(error.localizedDescription, privacy: .public)")
                // Nothing else is coming for this query: the photos in place stay.
                if let self {
                    listedQuery = query
                }
            }
        }
    }

    /// Lists the folder again and reads the headers that are missing. Safe to call while a scan runs.
    public func rescan() {
        guard scans else { return }
        guard scan == nil else {
            rescanRequested = true
            return
        }
        isScanning = true
        scan = Task { [weak self] in
            await self?.runScan()
            guard let self else { return }
            scan = nil
            isScanning = false
            if rescanRequested {
                rescanRequested = false
                rescan()
            }
        }
    }

    private func runScan() async {
        let clock = ContinuousClock()
        let start = clock.now
        do {
            _ = try await FolderIndexer(store: store).index(folder: folder, at: folderURL)
            loadError = nil
            logger.notice("Scanned \(self.displayName, privacy: .public) in \((clock.now - start).formatted(.units(allowed: [.seconds, .milliseconds])), privacy: .public)")
            // Only when it changed: every assignment redraws the sidebar's outline, and a scan
            // follows each move of photos, right as the drop that made it ends, which left the drop's
            // highlight on rows of the outline.
            let tree = try await FolderNode.tree(fromFilePaths: store.relativePaths(inFolder: id))
            if tree != subfolders {
                subfolders = tree
            }
            try await MetadataIndexer(store: store).run(folder: folder, at: folderURL) { [weak self] in
                await self?.currentPrioritized() ?? []
            }
        } catch {
            loadError = error.localizedDescription
            logger.error("Scan of \(self.displayName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func apply(_ all: [CatalogItem]) {
        apply(FolderDelivery(all, query: query))
    }

    /// Shows a listing; one made for an earlier query (a group of the map picked while it was
    /// being made) is made again for the current one.
    private func apply(_ listing: FolderDelivery) {
        guard listing.query == query else {
            apply(listing.all)
            return
        }
        if listedQuery != listing.query {
            listedQuery = listing.query
        }
        delivered = listing.all
        itemsByID = listing.itemsByID
        if listing.located != placed {
            placed = listing.located
            placesVersion += 1
        }
        rowsByID = listing.rowsByID
        listedDates = listing.listedDates
        assets = AssetCollection(listing.assets)
        if listing.videoCount != videoCount {
            videoCount = listing.videoCount
        }
        if listing.timeline != timeline {
            timeline = listing.timeline
        }
        prioritized = prioritized.filter { listing.itemsByID[$0]?.needsMetadata ?? true }
    }

    public func wholeLibrary(of _: LibraryAsset) -> LibrarySelection? {
        .folder(id)
    }

    public func asset(id: LibraryAsset.ID) -> LibraryAsset? {
        guard let uuid = UUID(uuidString: id), let item = itemsByID[uuid] else { return nil }
        return LibraryAsset(item)
    }

    public func index(of id: LibraryAsset.ID) -> Int? {
        UUID(uuidString: id).flatMap { rowsByID[$0] }
    }

    public func prioritize(_ asset: LibraryAsset) {
        guard let uuid = UUID(uuidString: asset.id), itemsByID[uuid]?.needsMetadata == true else { return }
        prioritized.insert(uuid)
    }

    private func currentPrioritized() -> Set<UUID> {
        prioritized
    }

    // MARK: - Images

    public var hasFileURLs: Bool {
        true
    }

    public func fileURL(for asset: LibraryAsset) -> URL? {
        guard let uuid = UUID(uuidString: asset.id), let item = itemsByID[uuid] else { return nil }
        return folderURL.appendingPathComponent(item.relativePath)
    }

    /// Edited photos: the thumbnail is cut from the cached preview of the real render; a missing preview
    /// is rebuilt once in the background. Others: Quick Look on the original. Both fit the box they are
    /// asked for, so filling a square takes a box as wide (or tall) as the photo's shape.
    public func thumbnail(for asset: LibraryAsset, pixelSize: CGSize, fit: ThumbnailFit) async -> CGImage? {
        guard let url = fileURL(for: asset) else { return nil }
        let pixelSize = fit.requestSize(forSquare: min(pixelSize.width, pixelSize.height), aspectRatio: asset.aspectRatio)
        if asset.hasEdit, let uuid = UUID(uuidString: asset.id), let item = itemsByID[uuid] {
            let cache = previewCache
            let fromCache = { @Sendable (key: PreviewCache.Key) in await Task.detached { cache.thumbnail(for: key, pixelSize: pixelSize) }.value }
            if let key = Self.previewKey(for: item), let cached = await fromCache(key) {
                return cached
            }
            if let key = await rebuildPreview(for: asset, originalModified: item.contentModified), let rebuilt = await fromCache(key) {
                return rebuilt
            }
        }
        return await FileImageLoader.thumbnail(at: url, pixelSize: pixelSize)
    }

    /// The file itself: a folder's video is on a disk the app can read.
    public func playerItem(for asset: LibraryAsset) async -> AVPlayerItem? {
        guard asset.isVideo, let url = fileURL(for: asset) else { return nil }
        return AVPlayerItem(url: url)
    }

    public func fullSizeImage(for asset: LibraryAsset) async -> CGImage? {
        guard let url = fileURL(for: asset) else { return nil }
        return await Task.detached(priority: .userInitiated) { FileImageLoader.fullSizeImage(at: url) }.value
    }

    // MARK: - Decisions (sidecar first, catalog second)

    public func setFavorite(_ isFavorite: Bool, for asset: LibraryAsset) async throws {
        try await writeBatched(.favorite(isFavorite), to: asset)
    }

    public func setRating(_ rating: Int, for asset: LibraryAsset) async throws {
        try await writeBatched(.rating(rating), to: asset)
    }

    public func setFlag(_ flag: ItemFlag, for asset: LibraryAsset) async throws {
        try await writeBatched(.flag(flag), to: asset)
    }

    public func setKeywords(_ keywords: [String], for asset: LibraryAsset) async throws {
        try await writeBatched(.keywords(keywords), to: asset)
    }

    public func captureDate(for asset: LibraryAsset) -> Date? {
        guard let uuid = UUID(uuidString: asset.id) else { return nil }
        return itemsByID[uuid]?.effectiveCaptureDate
    }

    /// The correction goes into the sidecar; the image keeps its header (see `apply(_:to:item:)`).
    public func setCaptureDate(_ date: Date?, for asset: LibraryAsset) async throws {
        try await writeBatched(.captureDate(date), to: asset)
    }

    /// The position goes into the sidecar; the image keeps its header (see `apply(_:to:item:)`).
    public func setLocation(_ location: GeoCoordinate?, for asset: LibraryAsset) async throws {
        try await writeBatched(.location(location), to: asset)
    }

    /// Every sidecar is read and written off the main actor in one go, then the decisions of all the
    /// photos are saved in one catalog transaction: written one by one, each save had the catalog's
    /// observation read the folder again (measured: 500 ratings in 7.2 s in Debug).
    public func write(_ changes: [AssetChangeRequest]) async -> [Int: any Error] {
        await sidecarWrites.acquire()
        defer { sidecarWrites.release() }
        let clock = ContinuousClock()
        let start = clock.now
        var failures: [Int: any Error] = [:]
        var jobs: [SidecarJob] = []
        for (index, request) in changes.enumerated() {
            guard let uuid = UUID(uuidString: request.asset.id), let item = itemsByID[uuid], let url = fileURL(for: request.asset) else {
                failures[index] = LibrarySourceError.assetUnavailable
                continue
            }
            jobs.append(SidecarJob(index: index, item: item, url: url, change: request.change))
        }
        await failures.merge(run(jobs)) { first, _ in first }
        logger.notice("Wrote \(jobs.count - failures.count) changes to sidecars, \(failures.count) failed, in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        return failures
    }

    /// Writes the sidecars of the jobs off the main actor, then their items to the catalog, and
    /// returns the errors by the jobs' indices. The caller holds `sidecarWrites`.
    private func run(_ jobs: [SidecarJob]) async -> [Int: any Error] {
        var failures: [Int: any Error] = [:]
        let results = await Task.detached { Self.writeSidecars(jobs) }.value
        var updated: [UUID: CatalogItem] = [:]
        var written: [Int] = []
        for (job, result) in zip(jobs, results) {
            switch result {
            case let .success(item):
                updated[item.id] = item
                written.append(job.index)
            case let .failure(error):
                failures[job.index] = LibrarySourceError.editingFailed(error.localizedDescription)
            }
        }
        do {
            try await store.saveDecisions(of: Array(updated.values))
            // Only the photos listed: the others aren't looked up here.
            for (id, item) in updated where itemsByID[id] != nil {
                itemsByID[id] = item
            }
        } catch {
            // The sidecars are written, and they win: the next scan brings the catalog back in line.
            written.forEach { failures[$0] = error }
        }
        return failures
    }

    /// A change to write into the sidecar of one image, with the catalog item it is mirrored into.
    private nonisolated struct SidecarJob: Sendable {
        var index: Int
        var item: CatalogItem
        var url: URL
        var change: AssetChange
    }

    /// Reads each sidecar (or starts one carrying the item's identifier), applies its change to it and
    /// to the item, writes it, and gives the item with the sidecar's new date. Changes to the same
    /// photo build on each other, in order.
    private nonisolated static func writeSidecars(_ jobs: [SidecarJob]) -> [Result<CatalogItem, any Error>] {
        var latest: [UUID: CatalogItem] = [:]
        return jobs.map { job in
            var item = latest[job.item.id] ?? job.item
            // An unreadable sidecar (older format) is replaced rather than migrated.
            var sidecar = (try? Sidecar.read(forImageAt: job.url)) ?? Sidecar(id: item.id)
            apply(job.change, to: &sidecar, item: &item)
            item.recipeDigest = sidecar.recipeDigest
            do {
                // The sidecar's own date is what the indexer compares against.
                item.sidecarModified = try write(sidecar, forImageAt: job.url)
                latest[item.id] = item
                return .success(item)
            } catch {
                return .failure(error)
            }
        }
    }

    /// What a change makes of the sidecar and of the catalog item that mirrors it. A capture date
    /// equal to the header's, or a position the header already gives (to a meter or so), is no
    /// correction at all, so undoing one leaves no trace of it; a nil location says the photo has
    /// none even when its header has one.
    private nonisolated static func apply(_ change: AssetChange, to sidecar: inout Sidecar, item: inout CatalogItem) {
        switch change {
        case let .favorite(isFavorite):
            sidecar.isFavorite = isFavorite
            item.isFavorite = isFavorite
        case let .rating(rating):
            sidecar.rating = rating
            item.rating = sidecar.rating
        case let .flag(flag):
            sidecar.flag = flag
            item.flag = flag
        case let .keywords(keywords):
            let cleaned = keywords.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            sidecar.keywords = cleaned
            item.keywords = cleaned
        case let .captureDate(date):
            var correction = date
            if let date, let own = item.captureDate, abs(date.timeIntervalSince(own)) < 1 {
                correction = nil
            }
            sidecar.captureDate = correction
            item.captureDateOverride = sidecar.captureDate
        case let .location(location):
            let correction = LocationCorrection.between(file: item.location, location: location)
            sidecar.location = correction
            item.locationCorrection = correction
        }
    }

    public func originalLocation(for asset: LibraryAsset) -> OriginalLocation? {
        guard let uuid = UUID(uuidString: asset.id), let item = itemsByID[uuid], item.locationCorrection != nil else { return nil }
        return OriginalLocation(coordinate: item.location)
    }

    public func resourceInfo(for asset: LibraryAsset) async -> AssetResourceInfo {
        AssetResourceInfo(isRAW: asset.isRAW, hasJPEGTwin: asset.pairedAssetID != nil, originalFileName: fileURL(for: asset)?.lastPathComponent)
    }

    /// The header is read on the spot (a few milliseconds), so the panel shows the file as it is now.
    /// The catalog answers when the file can't be reached (its volume is away).
    public func details(for asset: LibraryAsset, allowingDownload _: Bool) async -> AssetDetails {
        guard let uuid = UUID(uuidString: asset.id), let item = itemsByID[uuid] else { return AssetDetails(asset) }
        let url = folderURL.appendingPathComponent(item.relativePath)
        let isVideo = item.isVideo
        let header = await Task.detached(priority: .userInitiated) {
            isVideo ? try? await VideoMetadataReader.read(url) : try? ImageMetadataReader.read(url)
        }.value
        var metadata = header ?? ImageMetadata(item)
        // Read again after the wait: the correction may have changed meanwhile.
        if let corrected = itemsByID[uuid]?.captureDateOverride {
            metadata?.captureDate = corrected
        }
        if let correction = itemsByID[uuid]?.locationCorrection {
            metadata?.location = correction.location
        }
        return AssetDetails(fileName: item.fileName, metadata: metadata)
    }

    public func editingInput(for asset: LibraryAsset) async throws -> EditingInput {
        guard !asset.isVideo else { throw LibrarySourceError.editingFailed("a video can't be edited") }
        guard let url = fileURL(for: asset) else { throw LibrarySourceError.assetUnavailable }
        let recipeData = await Task.detached { try? Sidecar.read(forImageAt: url)?.recipeData }.value
        return EditingInput(imageURL: url, recipeData: recipeData)
    }

    /// Writes the recipe into the sidecar and caches a preview of the render. The recipe is the edit;
    /// the original stays the only pixel file in the folder. A preview that can't be stored doesn't fail
    /// the save: the recipe is written, and the grid renders the preview again when it misses it.
    public func saveEdit(_ output: EditingOutput, for asset: LibraryAsset) async throws {
        let cache = previewCache
        if output.isReset {
            try await updateSidecar(for: asset) { sidecar, item in
                sidecar.recipeData = nil
                item.hasEdit = false
            }
            await Task.detached { cache.removePreviews(for: asset.id) }.value
            logger.notice("Removed recipe of \(asset.id, privacy: .public)")
            return
        }
        let updated = try await updateSidecar(for: asset) { sidecar, item in
            sidecar.recipeData = output.recipeData
            item.hasEdit = true
        }
        logger.notice("Saved recipe of \(asset.id, privacy: .public)")
        guard let key = Self.previewKey(for: updated) else { return }
        do {
            try await Task.detached { try cache.store(renderedJPEG: output.renderedJPEG, for: key) }.value
        } catch {
            logger.error("Preview of \(asset.id, privacy: .public) not stored: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func snapshotData(for asset: LibraryAsset) async throws -> Data? {
        guard let url = fileURL(for: asset) else { throw LibrarySourceError.assetUnavailable }
        return try await Task.detached { try Sidecar.read(forImageAt: url)?.snapshotData }.value
    }

    public func saveSnapshotData(_ data: Data?, for asset: LibraryAsset) async throws {
        try await updateSidecar(for: asset) { sidecar, _ in sidecar.snapshotData = data }
    }

    // MARK: - Deleting and duplicating (the files first, the catalog follows)

    /// One change to the files of the folder, described well enough to be made again after an undo.
    private nonisolated enum FileStep: Sendable {
        /// Images to move to the Trash, each with its sidecar.
        case trash([URL])
        /// Files to move back from the Trash to where they were.
        case restore([TrashedFile])
        /// Photos to copy: each is one image, or the images of a pair shown as one photo. The edit,
        /// if any, is the one the copy gets in place of the photo's.
        case duplicate([[URL]], with: CopiedEdit?)
        /// Photos to move inside the folder, each one image or a pair, after making `creating` (New
        /// Folder with Selection) and before removing `removing` if the move left it empty (its undo).
        case move([[FileMove]], creating: URL?, removing: URL?)
        /// A subfolder to rename, by its path from the root and the path it is to have.
        case renameFolder(from: String, to: String)
        /// RAW files to replace by JPEGs; made again after an undo, it is an exchange.
        case convert([RAWFileConversion], report: JPEGConversionReport)
        /// For each photo, files that take the place of others: the undo and the redo of a conversion.
        case exchange([FileExchange])
    }

    @discardableResult
    public func delete(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> Bool {
        let images = await imageFiles(of: assets).flatMap(\.self)
        guard !images.isEmpty else { throw LibrarySourceError.assetUnavailable }
        let inverse = try await fileSteps.run(.trash(images))
        fileSteps.register(inverse, named: "Delete \(MediaNoun(assets).title(count: assets.count))", with: undoManager)
        return true
    }

    /// Tells the folder that image files were just added to it by an import: they are listed at
    /// once, and the undo registered moves them to the Trash (the redo puts them back).
    public func registerImport(of images: [URL], undoManager: UndoManager?) {
        guard !images.isEmpty else { return }
        rescan()
        fileSteps.register(.trash(images), named: images.count == 1 ? "Import Photo" : "Import Photos", with: undoManager)
    }

    public func deletionNotice(for assets: [LibraryAsset]) -> String? {
        assets.count == 1 ? "Its file will be moved to the Trash." : "Their files will be moved to the Trash."
    }

    /// The image file, with the JPEG of a pair the listing shows as one photo (`imageFiles(of:)`);
    /// the sidecar stays: it holds the edit, which an unmodified original leaves behind.
    public func writeOriginalFiles(of asset: LibraryAsset, into directory: URL) async throws -> [URL] {
        guard let files = await imageFiles(of: [asset]).first else { throw LibrarySourceError.assetUnavailable }
        return try await Task.detached(priority: .userInitiated) {
            try files.map { file in
                let copy = directory.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.copyItem(at: file, to: copy)
                return copy
            }
        }.value
    }

    public func duplicate(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws {
        let photos = await imageFiles(of: assets)
        guard !photos.isEmpty else { throw LibrarySourceError.assetUnavailable }
        let inverse = try await fileSteps.run(.duplicate(photos, with: nil))
        fileSteps.register(inverse, named: "Duplicate", with: undoManager)
    }

    public func conversionNotice(for assets: [LibraryAsset]) -> String {
        assets.count == 1 ? "Its RAW file will be moved to the Trash." : "Their RAW files will be moved to the Trash."
    }

    public func hasCameraJPEG(for asset: LibraryAsset) async -> Bool {
        guard let twin = await twin(of: asset) else { return false }
        return UTType(twin.fileType)?.conforms(to: .jpeg) == true
    }

    /// The image shot with a RAW, whether the listing shows the two as one photo or not.
    private func twin(of asset: LibraryAsset) async -> CatalogItem? {
        guard let uuid = UUID(uuidString: asset.id), let item = itemsByID[uuid], item.isRAW, let twinID = item.pairedItemID,
              let twin = try? await store.item(id: twinID), !twin.isMissing
        else { return nil }
        return twin
    }

    public func keepRAWNotice(for assets: [LibraryAsset]) -> String {
        assets.count == 1 ? "Its JPEG file will be moved to the Trash." : "Their JPEG files will be moved to the Trash."
    }

    public func keepOnlyRAW(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        var twins: [LibraryAsset.ID: URL] = [:]
        var failures: [LibraryAsset.ID: any Error] = [:]
        for asset in assets {
            // The RAW must be there: its twin would otherwise be the photo's last file.
            if let raw = fileURL(for: asset), FileManager.default.fileExists(atPath: raw.path(percentEncoded: false)), let twin = await twin(of: asset) {
                twins[asset.id] = folderURL.appendingPathComponent(twin.relativePath)
            } else {
                failures[asset.id] = LibrarySourceError.assetUnavailable
            }
        }
        guard !twins.isEmpty else { return failures }
        let inverse = try await fileSteps.run(.trash(Array(twins.values)))
        fileSteps.register(inverse, named: "Keep Only RAW", with: undoManager)
        for (id, twin) in twins where FileManager.default.fileExists(atPath: twin.path(percentEncoded: false)) {
            failures[id] = LibrarySourceError.deletionFailed("“\(twin.lastPathComponent)” is still in the folder.")
        }
        return failures
    }

    public func convertToJPEG(_ conversions: [JPEGConversion], named actionName: String, undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        let report = JPEGConversionReport()
        var photos: [RAWFileConversion] = []
        for conversion in conversions {
            let asset = conversion.asset
            guard asset.isRAW, let raw = fileURL(for: asset) else {
                report.failures[asset.id] = LibrarySourceError.assetUnavailable
                continue
            }
            let twin = await twin(of: asset)
            photos.append(RAWFileConversion(assetID: asset.id, raw: raw, twin: twin.map { folderURL.appendingPathComponent($0.relativePath) },
                                            twinID: twin?.id, rendered: conversion.rendered))
        }
        let inverse = try await fileSteps.run(.convert(photos, report: report))
        fileSteps.register(inverse, named: actionName, with: undoManager)
        return report.failures
    }

    /// The recipe alone goes into the copy's sidecar: the grid renders the preview it misses.
    public func duplicate(_ asset: LibraryAsset, with edit: EditingOutput, undoManager: UndoManager?) async throws {
        let photos = await imageFiles(of: [asset])
        guard let shown = photos.first?.first else { throw LibrarySourceError.assetUnavailable }
        let copied = CopiedEdit(image: shown, recipeData: edit.isReset ? nil : edit.recipeData)
        let inverse = try await fileSteps.run(.duplicate(photos, with: copied))
        fileSteps.register(inverse, named: "Duplicate", with: undoManager)
    }

    @discardableResult
    public func move(_ assetIDs: [LibraryAsset.ID], toFolder path: String, undoManager: UndoManager?) async throws -> Int {
        let destination = try directory(at: path)
        let photos = try await moves(of: assetIDs, to: destination)
        guard !photos.isEmpty else { return 0 }
        let inverse = try await fileSteps.run(.move(photos, creating: nil, removing: nil))
        let moved = inverse.map(Self.photoCount) ?? 0
        fileSteps.register(inverse, named: moved == 1 ? "Move Photo" : "Move Photos", with: undoManager)
        return moved
    }

    public func moveToNewFolder(_ assetIDs: [LibraryAsset.ID], named name: String, in parentPath: String, undoManager: UndoManager?) async throws {
        let name = try Self.folderName(name)
        let parent = try directory(at: parentPath)
        let destination = parent.appendingPathComponent(name, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) else {
            throw LibrarySourceError.folderExists(name)
        }
        let photos = try await moves(of: assetIDs, to: destination)
        guard !photos.isEmpty else { throw LibrarySourceError.assetUnavailable }
        let inverse = try await fileSteps.run(.move(photos, creating: destination, removing: nil))
        fileSteps.register(inverse, named: "New Folder with Selection", with: undoManager)
    }

    /// Renames the subfolder at `path` (never the folder itself, whose parent the app may not write
    /// in) and returns its new path. Its photos keep their identifiers and sidecars, which travel
    /// with it; the catalog follows at once. Undoing gives it back its name.
    @discardableResult
    public func renameFolder(at path: String, to name: String, undoManager: UndoManager?) async throws -> String {
        let name = try Self.folderName(name)
        var components = path.split(separator: "/").map(String.init)
        guard let old = components.popLast() else { throw LibrarySourceError.movingFailed("“\(displayName)” can't be renamed from Qaama.") }
        guard old != name else { return path }
        let newPath = (components + [name]).joined(separator: "/")
        let inverse = try await fileSteps.run(.renameFolder(from: path, to: newPath))
        fileSteps.register(inverse, named: "Rename Folder", with: undoManager)
        return newPath
    }

    /// A name typed for a folder, trimmed; throws when a folder can't take it.
    private static func folderName(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":") else {
            throw LibrarySourceError.invalidFolderName(name)
        }
        return name
    }

    /// The undo moves the copies to the Trash. The folder is scanned again by the source that scans
    /// it: a view that doesn't (a preset's) lists the copies once its watcher has seen them.
    @discardableResult
    public func add(_ files: [URL], toFolder path: String, undoManager: UndoManager?) async throws -> Int {
        let destination = try directory(at: path)
        let outcome = await Task.detached(priority: .userInitiated) { PhotoFiles.copy(files, into: destination) }.value
        if let error = outcome.firstError {
            logger.error("Adding files to \(self.displayName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            if outcome.images.isEmpty {
                throw LibrarySourceError.addingFailed(error.localizedDescription)
            }
        }
        guard !outcome.images.isEmpty else { return 0 }
        logger.notice("Added \(outcome.images.count) of \(files.count) files to \(self.displayName, privacy: .public)")
        rescan()
        fileSteps.register(.trash(outcome.images), named: outcome.images.count == 1 ? "Add Photo" : "Add Photos", with: undoManager)
        return outcome.images.count
    }

    /// Each photo's files are written by `source` into a folder of the app's first, then copied in
    /// (`PhotoFiles.copy(_:into:)`). The undo moves the copies to the Trash, sidecars with them.
    @discardableResult
    public func copy(_ assets: [LibraryAsset], from source: any LibrarySource, toFolder path: String, undoManager: UndoManager?) async throws -> Int {
        let destination = try directory(at: path)
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Copy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let clock = ContinuousClock()
        let start = clock.now
        var images: [URL] = []
        var copied = 0
        var firstError: (any Error)?
        for asset in assets {
            do {
                let directory = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let files = try await source.writeOriginalFiles(of: asset, into: directory)
                let photo = await IncomingPhoto(files: files, isFavorite: asset.isFavorite, rating: asset.rating, flag: asset.flag,
                                                keywords: source.keywords(for: asset), captureDate: source.captureDate(for: asset),
                                                location: source.location(for: asset), recipeData: asset.hasEdit ? source.recipeData(for: asset) : nil,
                                                snapshotData: try? source.snapshotData(for: asset))
                let made = try await Task.detached(priority: .userInitiated) { try PhotoFiles.copy(photo, into: destination) }.value
                images += made
                copied += made.isEmpty ? 0 : 1
            } catch {
                logger.error("Copying \(asset.id, privacy: .public) into \(self.displayName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                firstError = firstError ?? error
            }
        }
        if let firstError, copied == 0 {
            throw LibrarySourceError.addingFailed(firstError.localizedDescription)
        }
        logger.notice("Copied \(copied) of \(assets.count) photos from \(source.displayName, privacy: .public) into \(self.displayName, privacy: .public) in \((clock.now - start).formatted(.units(allowed: [.seconds, .milliseconds])), privacy: .public)")
        guard !images.isEmpty else { return 0 }
        rescan()
        fileSteps.register(.trash(images), named: copied == 1 ? "Copy Photo" : "Copy Photos", with: undoManager)
        return copied
    }

    /// Read from the sidecar, without the pixels.
    public func recipeData(for asset: LibraryAsset) async -> Data? {
        guard let url = fileURL(for: asset) else { return nil }
        return await Task.detached { try? Sidecar.read(forImageAt: url)?.recipeData }.value
    }

    /// The directory of the folder at a path from its root ("" for the root), which must stay inside it.
    private func directory(at path: String) throws -> URL {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.contains(where: { $0 == ".." || $0 == "." }) else {
            throw LibrarySourceError.movingFailed("“\(path)” isn't a folder of “\(displayName)”.")
        }
        return components.reduce(folderURL) { $0.appendingPathComponent(String($1), isDirectory: true) }
    }

    /// The files to move for these photos, one list per photo: the image, and the other half of its
    /// pair whichever half was chosen, so a pair stays together. The catalog is asked rather than
    /// the listing: the photos may come from a grid that shows them otherwise (a keyword, a date)
    /// and the twin is hidden from it. Photos of other libraries are left out, and so are those
    /// already in `destination`.
    private func moves(of assetIDs: [LibraryAsset.ID], to destination: URL) async throws -> [[FileMove]] {
        let chosen = try await store.items(ids: assetIDs.compactMap(UUID.init(uuidString:))).filter { $0.folderID == id && !$0.isMissing }
        let chosenIDs = Set(chosen.map(\.id))
        let twins = try await store.items(ids: chosen.compactMap(\.pairedItemID).filter { !chosenIDs.contains($0) })
        let twinsByID = Dictionary(twins.filter { $0.folderID == id && !$0.isMissing }.map { ($0.id, $0) }) { first, _ in first }
        let target = destination.standardizedFileURL.path(percentEncoded: false)
        var taken: Set<UUID> = []
        var photos: [[FileMove]] = []
        for item in chosen where !taken.contains(item.id) {
            let items = [item] + (item.pairedItemID.flatMap { twinsByID[$0] }.map { [$0] } ?? [])
            taken.formUnion(items.map(\.id))
            let files = items.map { folderURL.appendingPathComponent($0.relativePath) }
            guard files[0].deletingLastPathComponent().standardizedFileURL.path(percentEncoded: false) != target else { continue }
            photos.append(files.map { FileMove(from: $0, to: destination.appendingPathComponent($0.lastPathComponent)) })
        }
        return photos
    }

    /// How many photos a step moves; one for any other step.
    private static func photoCount(of step: FileStep) -> Int {
        if case let .move(photos, _, _) = step {
            return photos.count
        }
        return 1
    }

    /// Makes a change to the files and returns the step that reverts it. The Trash gives a file
    /// back as it was, sidecar included: a photo deleted then restored is the same photo, with the
    /// same identifier, since the catalog knows its file again (see `FolderIndexer`).
    private func perform(_ step: FileStep) async throws -> FileStep? {
        let trash = trash
        let clock = ContinuousClock()
        let start = clock.now
        switch step {
        case let .trash(images):
            let outcome = await Task.detached(priority: .userInitiated) { PhotoFiles.trash(imagesAt: images, into: trash) }.value
            try report(outcome, as: LibrarySourceError.deletionFailed)
            // The listing follows at once, without waiting for the folder to be listed again; and a
            // source that doesn't scan (the map of every library) has no other way to find out.
            _ = try? await store.markMissing(inFolder: id, relativePaths: outcome.images.compactMap(relativePath))
            rescan()
            logger.notice("Moved \(outcome.images.count) photos to the Trash in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return outcome.trashed.isEmpty ? nil : .restore(outcome.trashed)
        case let .restore(files):
            let outcome = await Task.detached(priority: .userInitiated) { PhotoFiles.restore(files) }.value
            try report(outcome, as: LibrarySourceError.editingFailed)
            rescan()
            logger.notice("Put \(outcome.images.count) photos back from the Trash")
            return outcome.images.isEmpty ? nil : .trash(outcome.images)
        case let .duplicate(photos, edit):
            let outcome = await Task.detached(priority: .userInitiated) { PhotoFiles.duplicate(photos, with: edit) }.value
            try report(outcome, as: LibrarySourceError.duplicationFailed)
            rescan()
            logger.notice("Duplicated \(photos.count) photos in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return outcome.images.isEmpty ? nil : .trash(outcome.images)
        case let .move(photos, creating, removing):
            let outcome = await Task.detached(priority: .userInitiated) {
                let outcome = PhotoFiles.move(photos, creating: creating)
                // The new folder of New Folder with Selection, once its undo took everything out.
                if let removing {
                    PhotoFiles.removeIfEmpty(removing)
                }
                return outcome
            }.value
            if let error = outcome.firstError {
                logger.error("A move in \(self.displayName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                if outcome.moved.isEmpty {
                    throw LibrarySourceError.movingFailed(error.localizedDescription)
                }
            }
            // The listing follows at once, as for a deletion; the scan then finds the files where the catalog says.
            var paths: [String: String] = [:]
            for file in outcome.moved.joined() {
                if let old = relativePath(of: file.from), let new = relativePath(of: file.to) {
                    paths[old] = new
                }
            }
            _ = try? await store.relocate(inFolder: id, paths: paths)
            rescan()
            logger.notice("Moved \(outcome.moved.count) photos in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            guard !outcome.moved.isEmpty else { return nil }
            return .move(outcome.moved.map { $0.map(\.reversed) }, creating: removing, removing: creating)
        case let .renameFolder(from, to):
            let source = try directory(at: from), destination = try directory(at: to)
            try await Task.detached(priority: .userInitiated) {
                let manager = FileManager.default
                // A change of case only names the same folder on a case-insensitive volume.
                let isSameFolder = from.lowercased() == to.lowercased()
                guard isSameFolder || !manager.fileExists(atPath: destination.path(percentEncoded: false)) else {
                    throw LibrarySourceError.folderExists(destination.lastPathComponent)
                }
                do {
                    try manager.moveItem(at: source, to: destination)
                } catch {
                    throw LibrarySourceError.movingFailed(error.localizedDescription)
                }
            }.value
            // The listing follows at once, as for a move; the scan then finds the files where the catalog says.
            _ = try? await store.relocateDirectory(inFolder: id, from: from, to: to)
            lastFolderRename = FolderRename(folderID: id, from: from, to: to)
            rescan()
            logger.notice("Renamed a subfolder of \(self.displayName, privacy: .public) in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return .renameFolder(from: to, to: from)
        case let .convert(photos, report):
            // A decision being saved would otherwise be read half way, or written next to a RAW that left.
            await sidecarWrites.acquire()
            defer { sidecarWrites.release() }
            let results = await Task.detached(priority: .userInitiated) {
                photos.map { photo in (photo.assetID, Result { try PhotoFiles.convert(photo, into: trash) }) }
            }.value
            var done: [FileExchange] = []
            for (assetID, result) in results {
                switch result {
                case let .success(exchange):
                    done.append(exchange)
                case let .failure(error):
                    logger.error("Converting \(assetID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                    report.failures[assetID] = error
                }
            }
            await filesWereExchanged(done.map { ($0.restoring.map(\.original), $0.removing) })
            logger.notice("Converted \(done.count) of \(photos.count) RAW photos in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return done.isEmpty ? nil : .exchange(done)
        case let .exchange(exchanges):
            await sidecarWrites.acquire()
            defer { sidecarWrites.release() }
            let results = await Task.detached(priority: .userInitiated) {
                exchanges.map { exchange in Result { try PhotoFiles.exchange(exchange, into: trash) } }
            }.value
            var done: [FileExchange] = []
            var firstError: (any Error)?
            for result in results {
                switch result {
                case let .success(exchange):
                    done.append(exchange)
                case let .failure(error):
                    logger.error("Exchanging files with the Trash failed: \(error.localizedDescription, privacy: .public)")
                    firstError = firstError ?? error
                }
            }
            if done.isEmpty, let firstError {
                throw LibrarySourceError.editingFailed(firstError.localizedDescription)
            }
            await filesWereExchanged(done.map { ($0.restoring.map(\.original), $0.removing) })
            logger.notice("Exchanged the files of \(done.count) photos with the Trash")
            return done.isEmpty ? nil : .exchange(done)
        }
    }

    /// Images left the folder for others: the listing drops them at once, but those whose name was
    /// taken by the image that came, and the scan finds the rest.
    private func filesWereExchanged(_ exchanges: [(left: [URL], came: [URL])]) async {
        let came = Set(exchanges.flatMap(\.came))
        let gone = exchanges.flatMap(\.left).filter { !PhotoFiles.isSidecar($0) && !came.contains($0) }
        _ = try? await store.markMissing(inFolder: id, relativePaths: gone.compactMap(relativePath))
        rescan()
    }

    /// Logs what a change to the files couldn't do, and throws it when it could do nothing at all.
    private func report(_ outcome: PhotoFiles.Outcome, as failure: (String) -> LibrarySourceError) throws {
        guard let error = outcome.firstError else { return }
        logger.error("A change to the files of \(self.displayName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        if outcome.images.isEmpty {
            throw failure(error.localizedDescription)
        }
    }

    /// The image files of these photos, one list per photo: a RAW comes with the JPEG shot with it
    /// when the listing shows the pair as one photo, so the pair is deleted or copied as one. The
    /// hidden twin isn't among the items delivered: the catalog is asked for it.
    private func imageFiles(of assets: [LibraryAsset]) async -> [[URL]] {
        var photos: [[URL]] = []
        let chosen = Set(assets.map(\.id))
        for asset in assets {
            guard let uuid = UUID(uuidString: asset.id), let item = itemsByID[uuid] else { continue }
            var images = [folderURL.appendingPathComponent(item.relativePath)]
            if !query.includesPairedJPEGs, item.isRAW, let twinID = item.pairedItemID, !chosen.contains(twinID.uuidString),
               let twin = try? await store.item(id: twinID), !twin.isMissing
            {
                images.append(folderURL.appendingPathComponent(twin.relativePath))
            }
            photos.append(images)
        }
        return photos
    }

    /// The path of a file of the folder as the catalog spells it (see `FolderLister`); nil outside
    /// the folder. Both paths are taken as they are, not standardized: the file may be gone, and a
    /// path is only relieved of its "/private" for a file that exists.
    private func relativePath(of url: URL) -> String? {
        let root = folderURL.path(percentEncoded: false)
        let path = url.path(percentEncoded: false)
        guard path.hasPrefix(root) else { return nil }
        return String(String(path.dropFirst(root.count)).trimmingPrefix("/"))
    }

    /// Waits for the changes to the files in flight, undos and redos included; for tests.
    func waitUntilFilesAreIdle() async {
        await fileSteps.waitUntilIdle()
    }

    /// Reads the sidecar (or starts one carrying the item's identifier), lets `change` edit it together
    /// with the catalog item, writes the sidecar, then saves the item's decisions with the sidecar's
    /// new date.
    ///
    /// One write at a time: two changes close together (a rating then a flag, an undo while a keyword
    /// is saved) would otherwise both read the sidecar as it was, and the second write lose the first.
    /// The item is read once the turn comes, for the same reason. Files are read and written off the
    /// main actor.
    @discardableResult
    private func updateSidecar(for asset: LibraryAsset, change: (inout Sidecar, inout CatalogItem) -> Void) async throws -> CatalogItem {
        await sidecarWrites.acquire()
        defer { sidecarWrites.release() }
        guard let uuid = UUID(uuidString: asset.id), var item = itemsByID[uuid], let url = fileURL(for: asset) else {
            throw LibrarySourceError.assetUnavailable
        }
        // An unreadable sidecar (older format) is replaced rather than migrated.
        var sidecar = await Task.detached { try? Sidecar.read(forImageAt: url) }.value ?? Sidecar(id: uuid)
        change(&sidecar, &item)
        item.recipeDigest = sidecar.recipeDigest
        let written = sidecar
        do {
            // The sidecar's own date is what the indexer compares against.
            item.sidecarModified = try await Task.detached { try Self.write(written, forImageAt: url) }.value
        } catch {
            throw LibrarySourceError.editingFailed(error.localizedDescription)
        }
        try await store.saveDecisions(of: item)
        itemsByID[uuid] = item
        return item
    }

    /// Writes (or removes) the sidecar of an image and returns its new date, nil when there is none.
    private nonisolated static func write(_ sidecar: Sidecar, forImageAt url: URL) throws -> Date? {
        try sidecar.write(forImageAt: url)
        guard !sidecar.isEmpty else { return nil }
        return try? Sidecar.url(for: url).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Where the preview of an item's edit is cached; nil for a photo without one.
    private static func previewKey(for item: CatalogItem) -> PreviewCache.Key? {
        item.recipeDigest.map { PreviewCache.Key(assetID: item.id.uuidString, originalModified: item.contentModified, recipeDigest: $0) }
    }

    /// Renders and stores the preview of an edited photo whose cache entry is missing, under the recipe
    /// the sidecar holds now. Returns where it was stored, or nil when no renderer is available, the
    /// render fails, or a rebuild is already running.
    private func rebuildPreview(for asset: LibraryAsset, originalModified: Date) async -> PreviewCache.Key? {
        guard let previewRenderer, !previewsInProgress.contains(asset.id) else { return nil }
        previewsInProgress.insert(asset.id)
        defer { previewsInProgress.remove(asset.id) }
        let cache = previewCache
        do {
            let input = try await editingInput(for: asset)
            guard let recipeData = input.recipeData else { return nil }
            let key = PreviewCache.Key(assetID: asset.id, originalModified: originalModified, recipeDigest: Sidecar.recipeDigest(of: recipeData))
            let jpeg = try await previewRenderer(input, recipeData)
            try await Task.detached { try cache.store(renderedJPEG: jpeg, for: key) }.value
            logger.notice("Rebuilt preview of \(asset.id, privacy: .public)")
            return key
        } catch {
            logger.error("Preview rebuild failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

private nonisolated extension LibraryQuery {
    /// What the catalog is asked: the query without the group picked on the map, which is a set of
    /// identifiers as long as the group is large; the source cuts it out of the answer itself.
    var catalogQuery: LibraryQuery {
        var query = self
        query.onlyAssetIDs = nil
        query.fixedAssetIDs = nil
        return query
    }
}

/// What a delivery of the catalog becomes for the grid and the map, for one query. Made off the
/// main actor: for 5,000 photos it takes 11 ms in Release and 30 to 90 ms in Debug, at every
/// delivery (each batch of headers read, each decision written).
private nonisolated struct FolderDelivery: Sendable {
    /// The query it was made for, the sort and the scopes of `assets`.
    let query: LibraryQuery
    /// What the catalog delivered, whatever group of the map `assets` is cut down to.
    let all: [CatalogItem]
    let itemsByID: [UUID: CatalogItem]
    let located: [LocatedAsset]
    let rowsByID: [UUID: Int]
    let listedDates: [Date?]
    let assets: [LibraryAsset]
    let videoCount: Int
    let timeline: DateTimeline?

    @concurrent static func make(_ all: [CatalogItem], query: LibraryQuery) async -> FolderDelivery {
        FolderDelivery(all, query: query)
    }

    init(_ all: [CatalogItem], query: LibraryQuery) {
        self.query = query
        self.all = all
        itemsByID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        // The map shows the photos whatever group of it is open, but never those outside the
        // photos this view is about (an import's).
        located = all.compactMap { item -> LocatedAsset? in
            if let fixed = query.fixedAssetIDs, !fixed.contains(item.id.uuidString) {
                return nil
            }
            return item.effectiveLocation.map { LocatedAsset(id: item.id.uuidString, coordinate: $0, captureDate: item.effectiveCaptureDate) }
        }
        let items = query.scopedAssetIDs.map { only in all.filter { only.contains($0.id.uuidString) } } ?? all
        rowsByID = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.element.id, $0.offset) })
        let byModification = query.sort == .modificationDate
        listedDates = items.map { byModification ? $0.sidecarModified ?? $0.contentModified : $0.effectiveCaptureDate }
        assets = items.map(LibraryAsset.init)
        videoCount = items.count(where: \.isVideo)
        timeline = query.sort == .captureDate ? DateTimeline(dates: items.lazy.map(\.effectiveCaptureDate)) : nil
    }
}

nonisolated extension LibraryAsset {
    /// The grid's view of a catalog item. The identifier is the item's UUID.
    init(_ item: CatalogItem) {
        self.init(
            id: item.id.uuidString,
            pixelWidth: item.pixelWidth ?? 0,
            pixelHeight: item.pixelHeight ?? 0,
            creationDate: item.effectiveCaptureDate ?? item.contentModified,
            isFavorite: item.isFavorite,
            rating: item.rating,
            flag: item.flag,
            keywords: item.keywords,
            modificationDate: item.sidecarModified ?? item.contentModified,
            hasEdit: item.hasEdit,
            isRAW: item.isRAW,
            pairedAssetID: item.pairedItemID?.uuidString,
            location: item.effectiveLocation
        )
        isVideo = item.isVideo
        duration = item.duration ?? 0
    }
}

/// Lets async work through one caller at a time, in the order they asked, without blocking a thread.
private final class SerialAccess {
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isBusy else {
            isBusy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Hands the turn to the next caller, which then holds it.
    func release() {
        if waiting.isEmpty {
            isBusy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

// MARK: - Keywords of photos not listed

/// The catalog holds every photo's keywords, as its sidecar does: a keyword put under another is
/// written into the sidecars of the photos that hold it, whatever this view lists.
extension FolderLibrarySource: KeywordRewriting {
    public var keywordLibraryID: String {
        id.uuidString
    }

    public func photosGiven(_ keywords: Set<String>) async throws -> [String: [String]] {
        var query = LibraryQuery()
        query.keywordScope = keywords
        query.includesPairedJPEGs = true
        let items = try await store.items(inFolder: id, query: query)
        return Dictionary(items.map { ($0.id.uuidString, $0.keywords) }) { first, _ in first }
    }

    public func keywords(ofPhotos ids: [String]) async throws -> [String: [String]] {
        let items = try await store.items(ids: ids.compactMap(UUID.init(uuidString:)))
        return Dictionary(items.filter { $0.folderID == id && !$0.isMissing }.map { ($0.id.uuidString, $0.keywords) }) { first, _ in first }
    }

    public func writeKeywords(_ keywords: [String: [String]]) async -> [String: any Error] {
        await sidecarWrites.acquire()
        defer { sidecarWrites.release() }
        let ids = Array(keywords.keys)
        let items: [CatalogItem]
        do {
            items = try await store.items(ids: ids.compactMap(UUID.init(uuidString:)))
        } catch {
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, error) })
        }
        let found = Dictionary(items.filter { $0.folderID == id }.map { ($0.id.uuidString, $0) }) { first, _ in first }
        var failures: [String: any Error] = [:]
        var jobs: [SidecarJob] = []
        for (index, photoID) in ids.enumerated() {
            guard let item = found[photoID], let wanted = keywords[photoID] else {
                failures[photoID] = LibrarySourceError.assetUnavailable
                continue
            }
            jobs.append(SidecarJob(index: index, item: item, url: folderURL.appendingPathComponent(item.relativePath), change: .keywords(wanted)))
        }
        for (index, error) in await run(jobs) {
            failures[ids[index]] = error
        }
        logger.notice("Rewrote the keywords of \(jobs.count - failures.count) photos, \(failures.count) failed")
        return failures
    }
}
