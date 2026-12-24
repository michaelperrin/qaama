import AVFoundation
import CoreGraphics
import Foundation
import ImageIOKit
import Observation

/// A collection of photos Qaama can browse: the Apple Photos library or a folder on disk.
///
/// Sources are observable main-actor objects so views can show their assets directly.
public protocol LibrarySource: AnyObject, Observable {
    /// Name shown in the sidebar and as the window title.
    var displayName: String { get }
    /// Photos of this source, in the order of its query. Random access only: large sources compute rows on demand.
    var assets: AssetCollection { get }
    /// How many of `assets` are videos, for the counts the window tells; 0 where none is listed.
    var videoCount: Int { get }
    /// One photo by identifier, without scanning the collection.
    func asset(id: LibraryAsset.ID) -> LibraryAsset?
    /// Position of a photo in `assets`, or nil when the current query doesn't list it.
    func index(of id: LibraryAsset.ID) -> Int?
    /// The photos with these identifiers, in no particular order; unknown identifiers are left out.
    /// What a command run on the selection resolves it with: a source whose lookups cost something
    /// apiece (Photos) answers the whole set at once. `assets(withIDs:)` gives them in the grid's order.
    func unorderedAssets(withIDs ids: some Collection<LibraryAsset.ID>) -> [LibraryAsset]
    /// What this source can store about a photo.
    var capabilities: Set<LibraryCapability> { get }
    /// Sorting and filtering of `assets`. Setting it refreshes the collection.
    var query: LibraryQuery { get set }
    /// The parts of a query this source honors; the UI disables the others.
    var queryCapabilities: Set<QueryCapability> { get }
    /// The months of `assets` and the rows each holds, for browsing by date; nil unless the photos are
    /// sorted by capture date. A source that reads its dates in the background first answers for the
    /// rows at the top (`DateTimeline.isComplete` is false), and keeps the previous answer while a
    /// change of the library is being read: it may then be a few rows off, see `DateTimeline.fitted(to:)`.
    var timeline: DateTimeline? { get }

    /// The date each row of `assets` is listed by, in order: the modification date when the query
    /// sorts by it, else the capture date; nil for a photo without one. What a library made of
    /// several sources weaves them together by. May take a moment for a large library: the work is
    /// done off the main actor.
    func listingDates() async -> [Date?]

    /// The sidebar's entry of the library that lists this photo among all its others: the Photos
    /// library for a photo of an album, a folder for a photo of a subdirectory. Asked per photo: a
    /// library made of several holds photos of each. Nil when no entry does (a card, deleted photos).
    func wholeLibrary(of asset: LibraryAsset) -> LibrarySelection?

    /// Lists the photos. Calling it again once loaded is a no-op.
    func load() async
    /// Thumbnail for a square of `pixelSize` a side (account for the screen's scale factor), with enough
    /// pixels to fill it or to fit in it, as `fit` says.
    func thumbnail(for asset: LibraryAsset, pixelSize: CGSize, fit: ThumbnailFit) async -> CGImage?
    /// A coarse thumbnail to show at once while `thumbnail(for:pixelSize:fit:)` is being made, for
    /// sources where that takes long (a card reads the whole file for it); nil when the source has
    /// nothing faster to offer.
    func quickThumbnail(for asset: LibraryAsset) async -> CGImage?
    /// Full-resolution image, oriented for display.
    func fullSizeImage(for asset: LibraryAsset) async -> CGImage?
    /// What plays a video (`LibraryAsset.isVideo`); nil for a photo, and when the video can't be
    /// reached. Each call gives a new item: an item plays in one player.
    func playerItem(for asset: LibraryAsset) async -> AVPlayerItem?
    /// Marks a photo as a favorite, or no longer.
    func setFavorite(_ isFavorite: Bool, for asset: LibraryAsset) async throws
    /// Sets the star rating (0 to 5) of a photo.
    func setRating(_ rating: Int, for asset: LibraryAsset) async throws
    func setFlag(_ flag: ItemFlag, for asset: LibraryAsset) async throws
    func setKeywords(_ keywords: [String], for asset: LibraryAsset) async throws
    /// Keywords of a photo, fetched on demand when the listing doesn't carry them.
    func keywords(for asset: LibraryAsset) async -> [String]
    /// When the photo was taken as the source holds it now, corrections included; nil when nothing says.
    /// Read from the source's current state, not from `asset`, which may be an older snapshot.
    func captureDate(for asset: LibraryAsset) -> Date?
    /// Corrects the capture date of a photo, without touching its file. Nil removes the correction
    /// where the source keeps one apart from the file's own date (folders).
    func setCaptureDate(_ date: Date?, for asset: LibraryAsset) async throws
    /// Where the photo was taken as the source holds it now, corrections included; nil when nothing
    /// says. Read from the source's current state, not from `asset`, which may be an older snapshot.
    func location(for asset: LibraryAsset) -> GeoCoordinate?
    /// Sets where a photo was taken, without touching its file; nil says it has no location. Setting
    /// what the file says removes the correction where the source keeps one apart from the file
    /// (folders), so writing back the location read before undoes a change exactly.
    func setLocation(_ location: GeoCoordinate?, for asset: LibraryAsset) async throws
    /// Writes many changes, as few transactions as the source allows, and returns the error of each
    /// one that failed, keyed by its position in `changes`; the others are written. What commands on
    /// the selection go through. By default, the setters one photo after the other.
    func write(_ changes: [AssetChangeRequest]) async -> [Int: any Error]
    /// What the photo's own file says of where it was taken, when the source holds a location of its
    /// own over it (`.originalLocation`); nil when it holds none, or keeps no other (Photos): there
    /// is then nothing to go back to.
    func originalLocation(for asset: LibraryAsset) -> OriginalLocation?

    /// Deletes photos from the library, as one step an undo reverts wherever the photos can be
    /// put back: the files of a folder go to the Trash, the photos of the Photos library to the
    /// app's own Recently Deleted (`PhotosTrash`), without leaving the Photos library. Deleted from
    /// Recently Deleted, they leave the Photos library once the user has agreed to the system's
    /// own question, and no undo is registered: PhotoKit can't take a photo back out of Photos'
    /// album of that name. The JPEG shot with a RAW goes with it when the listing shows the pair
    /// as one photo. False when nothing was deleted because the user declined.
    @discardableResult
    func delete(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> Bool
    /// What deleting these photos does, to say when asking for confirmation; nil when the source
    /// needs none asked, because the system asks by itself (Photos).
    func deletionNotice(for assets: [LibraryAsset]) -> String?
    /// Puts deleted photos back where they were listed, as one undoable step: what the source of
    /// the deleted photos does (`.restoration`).
    func restore(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws
    /// Makes a copy of each photo in the library, next to it, with its decisions and its saved
    /// edit. A pair shown as one photo is copied as a pair. Undoing deletes the copies.
    func duplicate(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws
    /// Same for one photo, the copy getting `edit` in place of the edit the photo has now: a
    /// new photo made from a version of this one, which is left as it is.
    func duplicate(_ asset: LibraryAsset, with edit: EditingOutput, undoManager: UndoManager?) async throws
    /// True when the camera shot a JPEG with this RAW, which can stay in its place.
    func hasCameraJPEG(for asset: LibraryAsset) async -> Bool
    /// Replaces RAW photos by JPEGs, as one undoable step (`.conversion`): the JPEG takes the photo's
    /// decisions, date, place and albums, the RAW goes where deleted photos go, and with it the
    /// JPEG the camera shot with it when a rendered one takes its place. A photo that can't be
    /// converted is left as it was; returns the error of each of those. `actionName` names the undo.
    func convertToJPEG(_ conversions: [JPEGConversion], named actionName: String, undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error]
    /// True when a RAW is known to come with the JPEG shot with it: told at once, for a menu, from
    /// what the listing or an earlier `resourceInfo(for:)` said; false until then.
    func isRAWPair(_ asset: LibraryAsset) -> Bool
    /// Deletes the JPEG shot with each of these RAW photos and keeps the RAW with its edit and
    /// decisions, as one undoable step (`.conversion`). Returns the error of each photo left as it was.
    func keepOnlyRAW(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error]
    /// Where the JPEGs go then, to say when asking for confirmation.
    func keepRAWNotice(for assets: [LibraryAsset]) -> String
    /// Where the RAW files go, to say when asking for confirmation.
    func conversionNotice(for assets: [LibraryAsset]) -> String
    /// Moves photos into a folder of the library, given by its path from the library's root ("" for
    /// the root), as one step an undo reverts: each image with its sidecar, and a RAW + JPEG pair
    /// whichever half was chosen, so the pair stays together. Photos already there, or not of this
    /// library, are left alone; a file whose name is taken there stays where it is, and the failure
    /// is thrown once nothing at all could move. Returns how many photos moved.
    @discardableResult
    func move(_ assetIDs: [LibraryAsset.ID], toFolder path: String, undoManager: UndoManager?) async throws -> Int
    /// Makes a folder named `name` in the folder at `parentPath` ("" for the root) and moves the
    /// photos into it, as one step: New Folder with Selection. Undoing moves them back, and removes
    /// the folder when nothing else was put in it.
    func moveToNewFolder(_ assetIDs: [LibraryAsset.ID], named name: String, in parentPath: String, undoManager: UndoManager?) async throws
    /// Copies image files from elsewhere (a drop from the Finder or another app) into the folder at
    /// `path` from the library's root ("" for the root), as one step an undo reverts. Files of the
    /// same name and size there already aren't copied again, files that aren't images are left out.
    /// Returns how many were copied; throws when none could be.
    @discardableResult
    func add(_ files: [URL], toFolder path: String, undoManager: UndoManager?) async throws -> Int
    /// Copies photos of another library (`source`: the Photos library, a folder) into this one, in the
    /// folder at `path` for a library of folders, in what it shows for the Photos library: each
    /// photo's original files as `source` writes them (RAW + JPEG together, downloaded from iCloud
    /// if needed), with what `source` holds of it (favorite, rating, keywords, corrected date and
    /// place) and, into a folder, Qaama's edit. One step an undo reverts. Returns how many photos
    /// were copied; throws when none could be.
    @discardableResult
    func copy(_ assets: [LibraryAsset], from source: any LibrarySource, toFolder path: String, undoManager: UndoManager?) async throws -> Int
    /// Qaama's own edit of a photo, as `editingInput` gives it but without its pixels where the
    /// library can (a folder's sidecar); nil when it has none, or the edit is another app's.
    func recipeData(for asset: LibraryAsset) async -> Data?

    /// The snapshots kept with a photo, as they were given to `saveSnapshotData`; nil when it has
    /// none. Throws when there may be some that can't be read.
    func snapshotData(for asset: LibraryAsset) async throws -> Data?
    /// Replaces the snapshots of a photo (a JSON object the library doesn't look into, as for a
    /// recipe); nil removes them. The photo's edit isn't touched.
    func saveSnapshotData(_ data: Data?, for asset: LibraryAsset) async throws

    /// Original pixels and previously saved recipe, to open the photo in the editor.
    func editingInput(for asset: LibraryAsset) async throws -> EditingInput
    /// Stores an edit non-destructively. Passing a recipe equal to the identity reverts the photo.
    func saveEdit(_ output: EditingOutput, for asset: LibraryAsset) async throws
    /// Called when the editor closes, so the source can release what it held for the edit.
    func endEditing(_ asset: LibraryAsset)
    /// Hint that the asset is on screen, so pending background work (metadata) serves it first.
    func prioritize(_ asset: LibraryAsset)
    /// What files back the asset (RAW, RAW + JPEG), fetched on demand when the listing doesn't know.
    func resourceInfo(for asset: LibraryAsset) async -> AssetResourceInfo
    /// File name and header of a photo, for the Info panel of the grid. Unless `allowingDownload` is
    /// true (the user asked for it), nothing is downloaded: a source whose original is elsewhere
    /// answers with what it knows and sets `isOriginalInCloud`.
    func details(for asset: LibraryAsset, allowingDownload: Bool) async -> AssetDetails
    /// The file on disk behind a photo, for showing it in the Finder; nil for sources whose files
    /// belong to another app (the Photos library) or when the photo is gone.
    func fileURL(for asset: LibraryAsset) -> URL?
    /// Writes the photo's original file, untouched and under its own name, into `directory` (which
    /// exists), and returns where: a photo without an edit dragged out of Qaama. One file, the one
    /// the library shows as the photo (the RAW of a folder's RAW + JPEG pair, the main file of a
    /// Photos pair). An original in iCloud is downloaded first.
    func writeOriginal(of asset: LibraryAsset, into directory: URL) async throws -> URL
    /// Writes every file the photo was taken as, untouched and under their own names, into
    /// `directory` (which exists), and returns where: both files of a RAW + JPEG pair, for Export
    /// Unmodified Original. Originals in iCloud are downloaded first.
    func writeOriginalFiles(of asset: LibraryAsset, into directory: URL) async throws -> [URL]
    /// The name of the file `writeOriginal` writes, told right away: a drag to the Finder must name
    /// its file before the file exists. Nil when the source can't tell.
    func originalFileName(for asset: LibraryAsset) -> String?
    /// True when `fileURL(for:)` answers for the photos of this source (folders); the same for the
    /// source's whole life. Views ask this rather than `fileURL(for:)` to decide whether to offer
    /// the Finder: a cell reading the source's items would be refreshed alone when they change, with
    /// a row that may no longer exist.
    var hasFileURLs: Bool { get }
    /// The grid shows the row at `index`: sources may warm the thumbnails around it, as the grid will ask
    /// for them (same size and fit).
    func prefetchThumbnails(around index: Int, pixelSize: CGSize, fit: ThumbnailFit)
    /// True when the source knows where its photos were taken without opening them one by one, so
    /// they can be shown on a map; the same for the source's whole life.
    var hasPlaces: Bool { get }
    /// The photos of the current listing that have a position, `LibraryQuery.onlyAssetIDs` left
    /// aside: the map shows where the groups it restricts to come from. May take a moment for a
    /// large library; the work is done off the main actor.
    func locatedAssets() async -> [LocatedAsset]
    /// Changes when `locatedAssets()` may answer differently for the same query: photos came or
    /// went, positions were read or corrected. A map in use is then loaded again.
    var placesVersion: Int { get }
    /// True when the library holding this photo files its photos in albums (the Photos library);
    /// `albumIDs(containing:)` then says which. Asked per photo: a library made of several holds
    /// photos of both kinds.
    func hasAlbums(for asset: LibraryAsset) -> Bool
    /// The albums a photo is in, by identifier, in no particular order; empty when it is in none,
    /// or when its library has no albums. Smart albums (Favorites) aren't among them.
    func albumIDs(containing asset: LibraryAsset) async -> [String]
    /// How far a background index this source's listing relies on is, or nil when none is being built.
    var indexingProgress: IndexingProgress? { get }
    /// A sentence to show with the photos while indexing makes the current listing provisional, or nil
    /// when what is shown is final.
    var indexingNotice: String? { get }
    /// True while the photos shown are still those of an earlier query: a filter, a search or a sort
    /// is being applied. Observable, for the window to say so.
    var isApplyingQuery: Bool { get }
    /// The cameras and lenses the photos of the library were taken with, for the Filter panel to
    /// offer: empty where the source has no `.cameraSettings`. Read off the main actor.
    func cameraChoices() async -> CameraChoices
}

/// The camera models and lens names found in a library's photos, each once, sorted for a menu.
public nonisolated struct CameraChoices: Hashable, Sendable {
    public var cameras: [String]
    public var lenses: [String]

    public init(cameras: [String] = [], lenses: [String] = []) {
        self.cameras = cameras
        self.lenses = lenses
    }

    /// The names of both, each once, in the order a menu lists them.
    public func merged(with other: CameraChoices) -> CameraChoices {
        CameraChoices(cameras: Self.sorted(cameras + other.cameras), lenses: Self.sorted(lenses + other.lenses))
    }

    /// Each name once, in the order of the Finder.
    public static func sorted(_ names: some Sequence<String>) -> [String] {
        Set(names).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Progress of a background indexing pass.
public nonisolated struct IndexingProgress: Hashable, Sendable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }

    /// From 0 to 1; 1 when there is nothing to index.
    public var fraction: Double {
        total > 0 ? min(Double(done) / Double(total), 1) : 1
    }
}

/// Which kind of files stand behind a photo.
public nonisolated struct AssetResourceInfo: Hashable, Sendable {
    public var isRAW: Bool
    /// A JPEG shot together with the RAW: a paired file in a folder, an alternate resource in Photos.
    public var hasJPEGTwin: Bool
    /// The file name the photo was imported or shot under, extension included; exports are named after it.
    public var originalFileName: String?

    public init(isRAW: Bool, hasJPEGTwin: Bool, originalFileName: String? = nil) {
        self.isRAW = isRAW
        self.hasJPEGTwin = hasJPEGTwin
        self.originalFileName = originalFileName
    }

    public init(_ asset: LibraryAsset) {
        self.init(isRAW: asset.isRAW, hasJPEGTwin: asset.pairedAssetID != nil)
    }
}

public extension LibrarySource {
    /// A linear scan; sources that can do better override it.
    func index(of id: LibraryAsset.ID) -> Int? {
        assets.firstIndex { $0.id == id }
    }

    /// The photo `offset` places after `id` in `assets` (negative: before), for stepping through
    /// the library from the editor. Nil at either end, or when `id` is no longer listed.
    func neighbor(of id: LibraryAsset.ID, offset: Int) -> LibraryAsset.ID? {
        guard let index = index(of: id) else { return nil }
        let target = index + offset
        return assets.indices.contains(target) ? assets[target].id : nil
    }

    /// The photos with these identifiers in the order `assets` lists them, which is the order the
    /// grid shows them in: a selection is a set, and what is made from it in sequence (numbered
    /// exports) must not come out in the set's arbitrary order. Photos the current query no longer
    /// lists come last; unknown identifiers are left out.
    func assets(withIDs ids: some Collection<LibraryAsset.ID>) -> [LibraryAsset] {
        unorderedAssets(withIDs: ids).map { (row: index(of: $0.id) ?? Int.max, asset: $0) }
            .sorted { ($0.row, $0.asset.id) < ($1.row, $1.asset.id) }
            .map(\.asset)
    }

    /// One lookup per identifier; sources whose lookups cost something apiece override it.
    func unorderedAssets(withIDs ids: some Collection<LibraryAsset.ID>) -> [LibraryAsset] {
        ids.compactMap { asset(id: $0) }
    }

    /// A thumbnail that fills its square, for the places that show one photo at a fixed size.
    func thumbnail(for asset: LibraryAsset, pixelSize: CGSize) async -> CGImage? {
        await thumbnail(for: asset, pixelSize: pixelSize, fit: .fill)
    }

    var timeline: DateTimeline? {
        nil
    }

    func wholeLibrary(of _: LibraryAsset) -> LibrarySelection? {
        nil
    }

    /// From the rows themselves; sources whose rows cost something to build override it.
    func listingDates() async -> [Date?] {
        let byModification = query.sort == .modificationDate
        return assets.map { byModification ? $0.modificationDate : $0.creationDate }
    }

    func endEditing(_: LibraryAsset) {}
    func prioritize(_: LibraryAsset) {}
    func setFavorite(_: Bool, for _: LibraryAsset) async throws {
        throw LibrarySourceError.unsupported(.favorite)
    }

    func setFlag(_: ItemFlag, for _: LibraryAsset) async throws {
        throw LibrarySourceError.unsupported(.flag)
    }

    func setKeywords(_: [String], for _: LibraryAsset) async throws {
        throw LibrarySourceError.unsupported(.keywords)
    }

    func keywords(for asset: LibraryAsset) async -> [String] {
        asset.keywords
    }

    func captureDate(for asset: LibraryAsset) -> Date? {
        asset.creationDate
    }

    func setCaptureDate(_: Date?, for _: LibraryAsset) async throws {
        throw LibrarySourceError.unsupported(.captureDate)
    }

    func location(for asset: LibraryAsset) -> GeoCoordinate? {
        self.asset(id: asset.id).map(\.location) ?? asset.location
    }

    func setLocation(_: GeoCoordinate?, for _: LibraryAsset) async throws {
        throw LibrarySourceError.unsupported(.location)
    }

    func write(_ changes: [AssetChangeRequest]) async -> [Int: any Error] {
        var failures: [Int: any Error] = [:]
        for (index, request) in changes.enumerated() {
            do {
                try await writeOne(request.change, to: request.asset)
            } catch {
                failures[index] = error
            }
        }
        return failures
    }

    func originalLocation(for _: LibraryAsset) -> OriginalLocation? {
        nil
    }

    func delete(_: [LibraryAsset], undoManager _: UndoManager?) async throws -> Bool {
        throw LibrarySourceError.unsupported(.deletion)
    }

    func deletionNotice(for _: [LibraryAsset]) -> String? {
        nil
    }

    func restore(_: [LibraryAsset], undoManager _: UndoManager?) async throws {
        throw LibrarySourceError.unsupported(.restoration)
    }

    func duplicate(_: [LibraryAsset], undoManager _: UndoManager?) async throws {
        throw LibrarySourceError.unsupported(.duplication)
    }

    func hasCameraJPEG(for _: LibraryAsset) async -> Bool {
        false
    }

    func isRAWPair(_ asset: LibraryAsset) -> Bool {
        asset.isRAW && asset.pairedAssetID != nil
    }

    func keepOnlyRAW(_: [LibraryAsset], undoManager _: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        throw LibrarySourceError.unsupported(.conversion)
    }

    func keepRAWNotice(for _: [LibraryAsset]) -> String {
        ""
    }

    func convertToJPEG(_: [JPEGConversion], named _: String, undoManager _: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        throw LibrarySourceError.unsupported(.conversion)
    }

    func conversionNotice(for _: [LibraryAsset]) -> String {
        ""
    }

    func move(_: [LibraryAsset.ID], toFolder _: String, undoManager _: UndoManager?) async throws -> Int {
        throw LibrarySourceError.unsupported(.moving)
    }

    func moveToNewFolder(_: [LibraryAsset.ID], named _: String, in _: String, undoManager _: UndoManager?) async throws {
        throw LibrarySourceError.unsupported(.moving)
    }

    func add(_: [URL], toFolder _: String, undoManager _: UndoManager?) async throws -> Int {
        throw LibrarySourceError.unsupported(.adding)
    }

    func copy(_: [LibraryAsset], from _: any LibrarySource, toFolder _: String, undoManager _: UndoManager?) async throws -> Int {
        throw LibrarySourceError.unsupported(.adding)
    }

    func duplicate(_: LibraryAsset, with _: EditingOutput, undoManager _: UndoManager?) async throws {
        throw LibrarySourceError.unsupported(.duplication)
    }

    func snapshotData(for _: LibraryAsset) async throws -> Data? {
        nil
    }

    func saveSnapshotData(_: Data?, for _: LibraryAsset) async throws {
        throw LibrarySourceError.unsupported(.editing)
    }

    /// Through the editing input, pixels included; sources that keep the recipe apart override it.
    func recipeData(for asset: LibraryAsset) async -> Data? {
        try? await editingInput(for: asset).recipeData
    }

    func resourceInfo(for asset: LibraryAsset) async -> AssetResourceInfo {
        AssetResourceInfo(asset)
    }

    func details(for asset: LibraryAsset, allowingDownload _: Bool) async -> AssetDetails {
        AssetDetails(asset)
    }

    func fileURL(for _: LibraryAsset) -> URL? {
        nil
    }

    var hasFileURLs: Bool {
        false
    }

    func originalFileName(for asset: LibraryAsset) -> String? {
        fileURL(for: asset)?.lastPathComponent
    }

    /// The one file `writeOriginal` writes; sources that know of pairs give both files.
    func writeOriginalFiles(of asset: LibraryAsset, into directory: URL) async throws -> [URL] {
        try await [writeOriginal(of: asset, into: directory)]
    }

    /// Copies the file behind the photo; sources without files on disk give their own.
    func writeOriginal(of asset: LibraryAsset, into directory: URL) async throws -> URL {
        guard let file = fileURL(for: asset) else { throw LibrarySourceError.assetUnavailable }
        return try await Task.detached(priority: .userInitiated) {
            let copy = directory.appendingPathComponent(file.lastPathComponent)
            try FileManager.default.copyItem(at: file, to: copy)
            return copy
        }.value
    }

    /// The files behind these photos, in the same order, leaving out those without one.
    func fileURLs(for assets: [LibraryAsset]) -> [URL] {
        assets.compactMap { fileURL(for: $0) }
    }

    func prefetchThumbnails(around _: Int, pixelSize _: CGSize, fit _: ThumbnailFit) {}

    func playerItem(for _: LibraryAsset) async -> AVPlayerItem? {
        nil
    }

    var videoCount: Int {
        0
    }

    func quickThumbnail(for _: LibraryAsset) async -> CGImage? {
        nil
    }

    var hasPlaces: Bool {
        false
    }

    func locatedAssets() async -> [LocatedAsset] {
        []
    }

    func cameraChoices() async -> CameraChoices {
        CameraChoices()
    }

    var isApplyingQuery: Bool {
        false
    }

    var placesVersion: Int {
        0
    }

    func hasAlbums(for _: LibraryAsset) -> Bool {
        false
    }

    func albumIDs(containing _: LibraryAsset) async -> [String] {
        []
    }

    var indexingProgress: IndexingProgress? {
        nil
    }

    var indexingNotice: String? {
        nil
    }
}

/// The location a photo's own file gives, kept apart from the one the library holds over it.
public nonisolated struct OriginalLocation: Hashable, Sendable {
    /// Nil when the file gives none.
    public var coordinate: GeoCoordinate?

    public init(coordinate: GeoCoordinate?) {
        self.coordinate = coordinate
    }
}

/// What a source can store about a photo, and what it can do with the photo itself.
public nonisolated enum LibraryCapability: Sendable, Hashable {
    case favorite
    case rating
    case flag
    case keywords
    /// Correcting when a photo was taken.
    case captureDate
    /// Setting or correcting where a photo was taken.
    case location
    /// Going back to the location the photo's own file gives, after setting another.
    case originalLocation
    /// Deleting photos from the library.
    case deletion
    /// Making a copy of a photo in the library.
    case duplication
    /// Replacing a RAW by a JPEG, or keeping one file of a RAW + JPEG pair.
    case conversion
    /// Putting deleted photos back in the library: the source that lists them.
    case restoration
    /// Moving photos from one folder of the library to another, a new one included.
    case moving
    /// Copying image files from elsewhere into a folder of the library (a drop from the Finder).
    case adding
    /// Opening a photo in the editor, storing its edit, pasting adjustments on it and exporting it:
    /// what the photos of a library allow, and those still on a card don't.
    case editing
}

/// Errors shared by the library sources.
public nonisolated enum LibrarySourceError: Error, LocalizedError, Sendable {
    case unsupported(LibraryCapability)
    case folderUnreadable(URL)
    case assetUnavailable
    case editingFailed(String)
    case deletionFailed(String)
    case duplicationFailed(String)
    case movingFailed(String)
    case addingFailed(String)
    /// A name a new folder can't take: empty, hidden, or with a slash or a colon.
    case invalidFolderName(String)
    /// A new folder whose name is taken where it was to be made.
    case folderExists(String)

    public var errorDescription: String? {
        switch self {
        case let .unsupported(capability):
            switch capability {
            case .favorite: "This library doesn't store favorites."
            case .rating: "This library doesn't store ratings."
            case .flag: "This library doesn't store flags."
            case .keywords: "This library doesn't store keywords."
            case .captureDate: "This library doesn't store corrected dates."
            case .location: "This library doesn't store locations."
            case .originalLocation: "This library doesn't keep the original location apart."
            case .deletion: "Photos can't be deleted from this library."
            case .duplication: "Photos can't be duplicated in this library."
            case .conversion: "Photos can't be converted in this library."
            case .restoration: "There is nothing to restore here."
            case .moving: "Photos can't be moved to another folder in this library."
            case .adding: "Files can't be added to this library."
            case .editing: "Photos can't be edited here: import them first."
            }
        case let .folderUnreadable(url):
            "The folder “\(url.lastPathComponent)” can't be read."
        case .assetUnavailable:
            "This photo is no longer available."
        case let .editingFailed(reason):
            "The edit couldn't be saved: \(reason)"
        case let .deletionFailed(reason):
            "The photos couldn't be deleted: \(reason)"
        case let .duplicationFailed(reason):
            "The photos couldn't be duplicated: \(reason)"
        case let .movingFailed(reason):
            "The photos couldn't be moved: \(reason)"
        case let .addingFailed(reason):
            "The photos couldn't be added: \(reason)"
        case let .invalidFolderName(name):
            name.isEmpty ? "A folder needs a name." : "“\(name)” can't be the name of a folder: it can't start with a period or hold a slash or a colon."
        case let .folderExists(name):
            "A folder named “\(name)” is already there. Choose another name."
        }
    }
}
