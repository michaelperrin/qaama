import Foundation
import Observation
import OSLog

/// All the libraries Qaama knows about: the Apple Photos library plus the folders the user added,
/// the latter persisted in the catalog store.
@Observable
public final class LibraryCatalog {
    public let photos: PhotosLibrarySource
    /// The photos of the Photos library deleted in Qaama, which every Photos source leaves out.
    public let photosTrash: PhotosTrash
    /// Those photos listed, to restore them or delete them from the Photos library.
    public let recentlyDeleted: PhotosLibrarySource
    /// Every photo of the Photos library and of the folders on one map. It reaches them through
    /// views of its own (`photosForMap`, `folderViews`), since it sets their query: filtering the
    /// map leaves the Photos library and the folders as their own entries show them.
    public let everywhere: CombinedLibrarySource
    /// The photos of the Photos library and of the folders taken in the period opened under Dates
    /// (`LibraryQuery.capturePeriod`), through views of its own as for the map.
    public let byDate: CombinedLibrarySource
    /// The years and months Dates lists in the sidebar.
    public let captureYears: CaptureYearList
    /// The photos of the Photos library and of the folders given the keyword opened under Keywords
    /// (`LibraryQuery.keywordScope`), through views of its own as for the map.
    public let byKeyword: CombinedLibrarySource
    /// Every photo of every folder added, in one grid woven by date (All Files, at the top of the
    /// sidebar's Folders), through views of its own as for the map.
    public let allFiles: CombinedLibrarySource
    /// The keywords given to photos, which Keywords lists in the sidebar.
    public let keywords: KeywordList
    /// Which keyword sits under which.
    public let keywordTree: KeywordTreeStore
    /// The folders the user added, kept apart from the catalog, which can be erased and rebuilt.
    private let folderList: FolderList
    /// Puts keywords under others, rewriting the photos of the Photos library and of the folders,
    /// through their own sources: the folders' hold their access to the folder.
    @ObservationIgnored public private(set) lazy var keywordOrganizer = KeywordOrganizer(store: keywordTree) { [weak self] in
        guard let self else { return [] }
        return (usesPhotos ? [photos] : []) + folders
    }

    public let photosAlbums = PhotosAlbumList()
    /// Creates and deletes the albums of the Photos library and files photos in them.
    public let photosAlbumEditor: PhotosAlbumEditor
    public private(set) var folders: [FolderLibrarySource] = []
    /// The sources of albums and of folders of albums, by PhotoKit identifier.
    private var albumSources: [String: PhotosLibrarySource] = [:]
    public private(set) var isLoaded = false
    /// Why the catalog on disk couldn't be opened, for the window to tell once; nil once told, or
    /// when it opened. The app then runs on a catalog in memory.
    public var storeProblem: String?
    /// The filters the user saved, each with the library it filters (`library(for:)`).
    public let filterPresets: FilterPresetStore
    /// The cards and cameras plugged in, to import photos from.
    public let cameras: CameraDevices
    /// The import settings saved under a name.
    public let importPresets: ImportPresetStore

    /// Renders full-size edits for sources that cache previews. Set once by the app.
    public var previewRenderer: PreviewRenderer? {
        didSet {
            folders.forEach { $0.previewRenderer = previewRenderer }
            folderViews.values.forEach { $0.previewRenderer = previewRenderer }
            dateFolderViews.values.forEach { $0.previewRenderer = previewRenderer }
            keywordFolderViews.values.forEach { $0.previewRenderer = previewRenderer }
            allFilesFolderViews.values.forEach { $0.previewRenderer = previewRenderer }
            for case let .folder(view, _, _) in presetLibraries.values {
                view.previewRenderer = previewRenderer
            }
        }
    }

    /// Where the newest photos are in every library listed by date, from Settings: given to each
    /// source as it is made, and to every source made so far when it changes. A library's Sort
    /// menu turns its own the other way until then.
    public var chronologicalOrder: ChronologicalOrder = .newestFirst {
        didSet {
            guard chronologicalOrder != oldValue else { return }
            for source in orderedSources {
                order(source)
            }
            cameras.chronologicalOrder = chronologicalOrder
        }
    }

    /// Whether the app uses the Apple Photos library, from Settings. Off, for those who only keep
    /// folders, access to it is never asked for: its entries aren't there (`holds(_:)`), the map,
    /// Dates and Keywords only show the folders, and what followed it (listings, albums, index)
    /// is let go. Nothing kept about its photos is lost: the index and the deleted photos are there
    /// again once it is back on.
    public var usesPhotos = true {
        didSet {
            guard usesPhotos != oldValue else { return }
            logger.notice("Photos library \(self.usesPhotos ? "on" : "off", privacy: .public)")
            captureYears.includesPhotos = usesPhotos
            keywords.includesPhotos = usesPhotos
            refreshEverywhere()
            if !usesPhotos {
                photosIndex.stop()
                photosAlbums.unload()
                photosSources.forEach { $0.unload() }
            }
        }
    }

    /// Every source made of the Photos library so far.
    private var photosSources: [PhotosLibrarySource] {
        let views = Array(presetLibraries.values) + Array(importLibraries.values)
        return [photos, recentlyDeleted, photosForMap, photosForDates, photosForKeywords] + Array(albumSources.values)
            + views.compactMap { $0.source as? PhotosLibrarySource }
    }

    /// What a filter preset shows: a view of its library that is the preset's own, so its filters
    /// leave the library as its own entry of the sidebar shows it.
    public enum PresetLibrary {
        case photos(PhotosLibrarySource)
        /// The view, the folder's own source (which scans it and watches it), and the subdirectory
        /// the preset is about, if any.
        case folder(FolderLibrarySource, scannedBy: FolderLibrarySource, path: String?)

        public var source: any LibrarySource {
            switch self {
            case let .photos(source): source
            case let .folder(view, _, _): view
            }
        }
    }

    private let store: CatalogStore
    private let photosIndexStore: PhotosIndexStore
    /// One index for the Photos library, shared by the library source and every album source.
    private let photosIndex: PhotosIndex
    private let previewCache: PreviewCache
    private let photosForMap: PhotosLibrarySource
    /// A second view of each folder, which follows the catalog without scanning: the folder's own
    /// source does that.
    private var folderViews: [UUID: FolderLibrarySource] = [:]
    private let photosForDates: PhotosLibrarySource
    /// A third view of each folder, for `byDate`.
    private var dateFolderViews: [UUID: FolderLibrarySource] = [:]
    private let photosForKeywords: PhotosLibrarySource
    /// A fourth view of each folder, for `byKeyword`.
    private var keywordFolderViews: [UUID: FolderLibrarySource] = [:]
    /// A fifth view of each folder, for `allFiles`.
    private var allFilesFolderViews: [UUID: FolderLibrarySource] = [:]
    /// The views made for the presets shown so far, kept for the session. Asked from views' bodies,
    /// hence not observed.
    @ObservationIgnored private var presetLibraries: [FilterPreset.ID: PresetLibrary] = [:]
    /// The views made for the imports shown so far, kept for the session.
    @ObservationIgnored private var importLibraries: [ImportRecord.ID: PresetLibrary] = [:]
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "LibraryCatalog")

    /// `filterPresets`, `photosTrash`, `keywordTree` and `folderList` are kept in memory unless a store with a file is handed in
    /// (the app's), and no card or camera is ever listed unless `cameras` come with a browser (the
    /// app's too).
    public init(store: CatalogStore, previewCache: PreviewCache = PreviewCache(), filterPresets: FilterPresetStore = FilterPresetStore(),
                cameras: CameraDevices = CameraDevices(), importPresets: ImportPresetStore = ImportPresetStore(),
                photosTrash: PhotosTrash = PhotosTrash(), keywordTree: KeywordTreeStore = KeywordTreeStore(),
                folderList: FolderList = FolderList())
    {
        self.folderList = folderList
        self.keywordTree = keywordTree
        self.photosTrash = photosTrash
        self.importPresets = importPresets
        self.store = store
        self.previewCache = previewCache
        self.filterPresets = filterPresets
        self.cameras = cameras
        photosIndexStore = PhotosIndexStore(catalog: store)
        photosIndex = PhotosIndex(store: photosIndexStore, library: PhotoKitIndexLibrary())
        photos = PhotosLibrarySource(index: photosIndex, trash: photosTrash)
        recentlyDeleted = PhotosLibrarySource(index: photosIndex, trash: photosTrash, listsTrash: true)
        photosForMap = PhotosLibrarySource(index: photosIndex, trash: photosTrash)
        everywhere = CombinedLibrarySource(displayName: "Map", members: [photosForMap])
        photosForDates = PhotosLibrarySource(index: photosIndex, trash: photosTrash)
        byDate = CombinedLibrarySource(displayName: "Dates", members: [photosForDates])
        captureYears = CaptureYearList(store: store, trash: photosTrash)
        photosForKeywords = PhotosLibrarySource(index: photosIndex, trash: photosTrash)
        byKeyword = CombinedLibrarySource(displayName: "Keywords", members: [photosForKeywords])
        allFiles = CombinedLibrarySource(displayName: "All Files", listsEverything: true)
        keywords = KeywordList(store: store)
        photosAlbumEditor = PhotosAlbumEditor(library: PhotoKitAlbumLibrary(), list: photosAlbums)
        // Opening the map of everything or a period scans the folders, as opening each of them does.
        let scanFolders: () async -> Void = { [weak self] in
            for folder in self?.folders ?? [] {
                await folder.load()
            }
        }
        everywhere.prepare = scanFolders
        byDate.prepare = scanFolders
        byKeyword.prepare = scanFolders
        allFiles.prepare = scanFolders
    }

    /// The sources the sidebar shows, and those made for presets and imports. The views of the
    /// folders that the map and Dates hold take their query from them.
    private var orderedSources: [any LibrarySource] {
        [photos, recentlyDeleted, everywhere, byDate, allFiles] + folders + Array(albumSources.values)
            + presetLibraries.values.map(\.source) + importLibraries.values.map(\.source)
    }

    private func order(_ source: any LibrarySource) {
        source.query = source.query.ordered(chronologicalOrder)
    }

    /// Restores the folders the user added (`FolderList`), sorted by name, and puts back in the
    /// catalog those it lost: their photos are then listed again from the folder and its sidecars,
    /// under the same identifiers. Unresolvable bookmarks are dropped. Without a saved list yet, the
    /// folders are the catalog's, where they used to be kept.
    public func load() async {
        guard !isLoaded else { return }
        cameras.start()
        await cameras.history?.load()
        await filterPresets.load()
        await photosTrash.load()
        await keywordTree.load()
        do {
            let saved = await folderList.load()
            var kept: [CatalogFolder] = []
            var restored: [FolderLibrarySource] = []
            var listed = saved ?? []
            if saved == nil {
                listed = try await store.folders()
            }
            for var folder in listed.sorted(by: { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }) {
                guard let (url, isStale) = try? SecurityBookmark.resolve(folder.bookmark) else {
                    logger.notice("Dropping folder \(folder.displayName, privacy: .public): its bookmark no longer resolves")
                    try await store.deleteFolder(id: folder.id)
                    continue
                }
                if isStale, let fresh = try? SecurityBookmark.make(for: url) {
                    folder.bookmark = fresh
                }
                try await store.ensure(folder)
                restored.append(makeSource(folder: folder, url: url))
                kept.append(folder)
            }
            if saved != kept {
                await folderList.save(kept)
            }
            folders = restored
            refreshEverywhere()
        } catch {
            logger.error("Couldn't restore folders: \(error.localizedDescription, privacy: .public)")
        }
        isLoaded = true
    }

    /// Adds a folder picked by the user and remembers it across launches.
    /// Returns the existing source when the folder is already in the catalog.
    @discardableResult
    public func addFolder(_ url: URL) async throws -> FolderLibrarySource {
        let standardized = url.standardizedFileURL
        if let existing = folders.first(where: { $0.folderURL.standardizedFileURL == standardized }) {
            return existing
        }
        let started = url.startAccessingSecurityScopedResource()
        defer {
            if started {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let folder = try CatalogFolder(bookmark: SecurityBookmark.make(for: url), displayName: url.lastPathComponent)
        try await store.save(folder)
        let source = makeSource(folder: folder, url: url)
        folders.append(source)
        await saveFolderList()
        refreshEverywhere()
        return source
    }

    public func removeFolder(_ folder: FolderLibrarySource) async throws {
        try await store.deleteFolder(id: folder.id)
        folders.removeAll { $0 === folder }
        await saveFolderList()
        folderViews[folder.id] = nil
        dateFolderViews[folder.id] = nil
        keywordFolderViews[folder.id] = nil
        allFilesFolderViews[folder.id] = nil
        refreshEverywhere()
    }

    /// Saves the folders shown as the list of folders added.
    private func saveFolderList() async {
        await folderList.save(folders.map(\.catalogFolder))
    }

    /// The folders first: they answer from memory when asked which source holds a photo.
    private func refreshEverywhere() {
        everywhere.setMembers(folders.compactMap { folderViews[$0.id] } + (usesPhotos ? [photosForMap] : []))
        byDate.setMembers(folders.compactMap { dateFolderViews[$0.id] } + (usesPhotos ? [photosForDates] : []))
        byKeyword.setMembers(folders.compactMap { keywordFolderViews[$0.id] } + (usesPhotos ? [photosForKeywords] : []))
        allFiles.setMembers(folders.compactMap { allFilesFolderViews[$0.id] })
    }

    /// A source scoped to a Photos album, created on first use and kept for the session.
    public func photosSource(for album: PhotosAlbum) -> PhotosLibrarySource {
        if let existing = albumSources[album.id] {
            return existing
        }
        let source = PhotosLibrarySource(album: album, index: photosIndex, trash: photosTrash)
        order(source)
        albumSources[album.id] = source
        return source
    }

    /// A source of every album under a folder of albums, created on first use and kept for the session.
    public func photosSource(for folder: PhotosAlbumFolder) -> PhotosLibrarySource {
        if let existing = albumSources[folder.id] {
            return existing
        }
        let source = PhotosLibrarySource(folder: folder, index: photosIndex, trash: photosTrash)
        order(source)
        albumSources[folder.id] = source
        return source
    }

    /// The view of its library a preset shows, made on first use with the preset's filters, so its
    /// first listing is the filtered one, and kept for the session. Nil when the library is gone
    /// (an album deleted, a folder removed) or, for an album, not listed yet (`photosAlbums.isLoaded`).
    public func library(for preset: FilterPreset) -> PresetLibrary? {
        presetLibraries = presetLibraries.filter { filterPresets.preset(id: $0.key) != nil }
        let known = presetLibraries[preset.id]
        let library: PresetLibrary
        switch preset.library {
        case .photos:
            library = known ?? .photos(PhotosLibrarySource(index: photosIndex, trash: photosTrash))
        case let .photosAlbum(id):
            guard let album = photosAlbums.album(id: id) else { return nil }
            library = known ?? .photos(PhotosLibrarySource(album: album, index: photosIndex, trash: photosTrash))
        case let .folder(id, path):
            // A folder removed and added again is another source: its view is made again.
            guard let folder = folders.first(where: { $0.id == id }) else { return nil }
            if case let .folder(view, scannedBy, _) = known, scannedBy === folder {
                library = .folder(view, scannedBy: folder, path: path)
            } else {
                library = .folder(folder.makeView(), scannedBy: folder, path: path)
            }
        }
        if known == nil {
            library.source.query.filters = preset.settings.filters()
            order(library.source)
        }
        presetLibraries[preset.id] = library
        return library
    }

    // MARK: - Keywords

    /// The keywords in use in the folders and in the Photos library, sorted as the Finder sorts
    /// names: what a keyword field offers to pick from. A flat list for now.
    public func knownKeywords() async -> [String] {
        let fromFolders = await (try? store.allKeywords()) ?? []
        let fromPhotos = usesPhotos ? await (try? photosIndexStore.allKeywords()) ?? [] : []
        return fromFolders.union(fromPhotos).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: - Imports

    /// What an import shows through: a view of its own of the library the photos went to, cut
    /// down to those photos, so the library's own entry of the sidebar stays as it is. Nil when
    /// the folder it went to was removed. Call `refreshImport(_:)` for the photos to be found.
    public func library(forImport record: ImportRecord) -> PresetLibrary? {
        if let known = importLibraries[record.id] {
            return known
        }
        let library: PresetLibrary
        switch record.destination {
        case .photos:
            let source = PhotosLibrarySource(index: photosIndex, trash: photosTrash)
            source.query.fixedAssetIDs = Set(record.photoIDs)
            library = .photos(source)
        case let .folder(id):
            guard let folder = folders.first(where: { $0.id == id }) else { return nil }
            let view = folder.makeView()
            view.previewRenderer = previewRenderer
            // Nothing until the files are found in the catalog: never the whole folder.
            view.query.fixedAssetIDs = []
            library = .folder(view, scannedBy: folder, path: nil)
        }
        order(library.source)
        importLibraries[record.id] = library
        return library
    }

    /// Finds the photos of an import in the catalog, for a folder: the files an import copied
    /// are only known there once the folder has been listed again, so this is called when the view
    /// shows and each time the folder's listing changes.
    public func refreshImport(_ record: ImportRecord) async {
        guard case let .folder(id) = record.destination, case let .folder(view, _, _) = library(forImport: record) else { return }
        let ids = await (try? store.itemIDs(inFolder: id, relativePaths: record.relativePaths)) ?? []
        let found = Set(ids.map(\.uuidString))
        if view.query.fixedAssetIDs != found {
            view.query.fixedAssetIDs = found
        }
    }

    private func makeSource(folder: CatalogFolder, url: URL) -> FolderLibrarySource {
        let source = FolderLibrarySource(folder: folder, url: url, store: store, previewCache: previewCache)
        source.previewRenderer = previewRenderer
        order(source)
        folderViews[folder.id] = source.makeView()
        dateFolderViews[folder.id] = source.makeView()
        keywordFolderViews[folder.id] = source.makeView()
        allFilesFolderViews[folder.id] = source.makeView()
        return source
    }
}
