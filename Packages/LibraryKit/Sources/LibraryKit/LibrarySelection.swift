import Foundation

/// Which library the sidebar shows in the detail column.
public nonisolated enum LibrarySelection: Hashable, Codable, Sendable {
    /// The map of the Photos library and every folder together.
    case map
    /// The photos of every library taken in a year or a month, opened under Dates.
    case capturePeriod(CapturePeriod)
    /// The photos of every library given a keyword, or one under it, opened under Keywords.
    case keyword(String)
    case photos
    case photosAlbum(PhotosAlbum.ID)
    /// The photos of every album under a folder of albums of the Photos library.
    case photosAlbumFolder(String)
    /// The photos of the Photos library deleted in Qaama.
    case recentlyDeleted
    /// Every photo of every folder added, at the top of the sidebar's Folders.
    case allFiles
    case folder(FolderLibrarySource.ID)
    /// A subdirectory of a folder, by relative path.
    case subfolder(FolderLibrarySource.ID, String)
    /// A library filtered as a preset says.
    case filterPreset(FilterPreset.ID)
    /// A card or a camera plugged in, to import from.
    case device(CameraLibrarySource.ID)
    /// The photos one of the last imports brought, in the library they went to.
    case importRecord(ImportRecord.ID)

    /// The sidebar's entry of the library a preset filters.
    public init(_ library: FilterPreset.Library) {
        switch library {
        case .photos: self = .photos
        case let .photosAlbum(id): self = .photosAlbum(id)
        case let .folder(id, path): self = path.map { .subfolder(id, $0) } ?? .folder(id)
        }
    }

    /// Whether the app opens on it again when it was the last one shown. Not a card or a camera,
    /// which one plugs in to import and may not be there next time, nor Recently Deleted, where
    /// one only passes.
    public var isRemembered: Bool {
        switch self {
        case .map, .capturePeriod, .keyword, .photos, .photosAlbum, .photosAlbumFolder, .allFiles, .folder, .subfolder, .filterPreset, .importRecord: true
        case .recentlyDeleted, .device: false
        }
    }
}

/// The library that holds every photo of what the window shows, which a part of it (an album, a
/// subdirectory, a preset, a filtered listing) can be left for.
public nonisolated enum WholeLibrary: Hashable, Sendable {
    case one(LibrarySelection)
    /// The photos come from several libraries: each has its own (`LibrarySource.wholeLibrary(of:)`).
    case ofEachPhoto
}

/// The library the window showed last, kept in the preferences so the app opens on it again.
///
/// In the preferences rather than in the system's own window restoration, which forgets it when
/// "Close windows when quitting an application" is on, as it is by default.
public nonisolated struct LastLibrary {
    static let key = "lastLibrary"
    static let placeKey = "lastLibraryPlace"

    /// Where the grid of a library was scrolled: the first photo showing, the row it had, how far
    /// its top was under the top of the grid, and its date, which finds the photos around it once
    /// it is gone.
    public struct Place: Codable, Equatable, Sendable {
        public var library: LibrarySelection
        public var assetID: LibraryAsset.ID
        public var row: Int
        public var top: Double?
        public var date: Date?

        public init(library: LibrarySelection, assetID: LibraryAsset.ID, row: Int, top: Double?, date: Date?) {
            self.library = library
            self.assetID = assetID
            self.row = row
            self.top = top
            self.date = date
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The last library shown that is worth opening on (`isRemembered`); nil when there is none
    /// yet. Setting any other leaves the one before in place.
    public var selection: LibrarySelection? {
        get {
            defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(LibrarySelection.self, from: $0) }
        }
        nonmutating set {
            guard let newValue, newValue.isRemembered, let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: Self.key)
        }
    }

    /// Where the grid of `library` was scrolled when the app was left on it; nil when it was left
    /// on another one, or on no grid.
    public func place(in library: LibrarySelection) -> Place? {
        let place = defaults.data(forKey: Self.placeKey).flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
        return place?.library == library ? place : nil
    }

    /// Keeps where the grid of a library is scrolled. Only for the library to open on: the place
    /// of another one (Recently Deleted) leaves what is kept alone.
    public func keep(_ place: Place) {
        guard place.library == selection, let data = try? JSONEncoder().encode(place) else { return }
        defaults.set(data, forKey: Self.placeKey)
    }

    /// Forgets the place kept for `library`, which shows no grid any more (its map).
    public func forgetPlace(in library: LibrarySelection) {
        if place(in: library) != nil {
            defaults.removeObject(forKey: Self.placeKey)
        }
    }
}

/// The rows of the sidebar's outlines that are open (folders of albums, folders on disk and their
/// subdirectories), by the identifier the sidebar gives each, and the sections that are collapsed,
/// kept in the preferences so the sidebar opens as it was left.
///
/// A row that is gone stays named here: whether it is can only be told once the albums and the
/// folders are listed, and its name costs nothing.
public nonisolated struct SidebarExpansion {
    static let key = "sidebarExpandedRows"
    static let collapsedSectionsKey = "sidebarCollapsedSections"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var rows: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.key) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: Self.key) }
    }

    /// The sections that are collapsed, unlike the rows: a section is open until it is collapsed.
    public var collapsedSections: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.collapsedSectionsKey) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: Self.collapsedSectionsKey) }
    }
}

/// Whether the user wants the Apple Photos library in the app, kept in the preferences.
public nonisolated enum PhotosUse: String, Sendable {
    public static let key = "photosUse"

    /// The first launch: the window asks where the photos are, and access to the Photos library
    /// isn't asked for until the user answers.
    case undecided
    case on
    case off

    /// The choice kept. Without one yet, someone who used the app already, always with the Photos
    /// library until this choice existed, goes on with it; the others are asked. Written at once:
    /// the next launch can no longer tell one from the other.
    public static func resolve(in defaults: UserDefaults = .standard) -> PhotosUse {
        if let kept = defaults.string(forKey: key).flatMap(PhotosUse.init(rawValue:)) {
            return kept
        }
        let use: PhotosUse = LastLibrary(defaults: defaults).selection == nil ? .undecided : .on
        defaults.set(use.rawValue, forKey: key)
        return use
    }
}

public extension LibraryCatalog {
    /// Whether an entry of the sidebar shows photos of the Photos library and nothing else: it goes
    /// with it (`usesPhotos`).
    func isOfPhotos(_ selection: LibrarySelection) -> Bool {
        switch selection {
        case .photos, .photosAlbum, .photosAlbumFolder, .recentlyDeleted: true
        case let .filterPreset(id): filterPresets.preset(id: id).map { isOfPhotos(LibrarySelection($0.library)) } ?? false
        case let .importRecord(id): cameras.history?.record(id: id).map(isOfPhotos) ?? false
        case .map, .capturePeriod, .keyword, .allFiles, .folder, .subfolder, .device: false
        }
    }

    func isOfPhotos(_ record: ImportRecord) -> Bool {
        if case .photos = record.destination {
            return true
        }
        return false
    }

    /// The saved filters the sidebar lists: not those of a Photos library that isn't used.
    var shownPresets: [FilterPreset] {
        filterPresets.presets.filter { usesPhotos || !isOfPhotos(LibrarySelection($0.library)) }
    }

    /// The imports the sidebar lists, as for the presets.
    var shownImports: [ImportRecord] {
        (cameras.history?.imports ?? []).filter { usesPhotos || !isOfPhotos($0) }
    }

    /// The library to show when the one on screen is gone: Photos, else every folder together; nil
    /// when there is none. `removed` is a folder about to leave.
    func home(without removed: FolderLibrarySource? = nil) -> LibrarySelection? {
        if usesPhotos {
            return .photos
        }
        return folders.contains { $0 !== removed } ? .allFiles : nil
    }

    /// The whole library behind an entry of the sidebar, itself when it is one; nil where there is
    /// none: a card, the deleted photos, a preset or an import that is gone.
    func wholeLibrary(of selection: LibrarySelection) -> WholeLibrary? {
        switch selection {
        case .photos, .photosAlbum, .photosAlbumFolder:
            .one(.photos)
        case .allFiles:
            .one(.allFiles)
        case let .folder(id), let .subfolder(id, _):
            .one(.folder(id))
        case .map, .capturePeriod, .keyword:
            .ofEachPhoto
        case let .filterPreset(id):
            filterPresets.preset(id: id).flatMap { wholeLibrary(of: LibrarySelection($0.library)) }
        case let .importRecord(id):
            switch cameras.history?.record(id: id)?.destination {
            case .photos: .one(.photos)
            case let .folder(id): .one(.folder(id))
            case nil: nil
            }
        case .recentlyDeleted, .device:
            nil
        }
    }

    /// Whether the library an entry of the sidebar names is there to be shown. Nil while what
    /// tells it is still being read (the folders and presets saved, the albums of the Photos
    /// library), as when the app opens on the library it was left on.
    ///
    /// A subdirectory is as its folder: whether it still exists takes a scan of the folder.
    func holds(_ selection: LibrarySelection) -> Bool? {
        // Not before the folders are read: they are what is shown instead.
        if !usesPhotos, isOfPhotos(selection) {
            return isLoaded ? false : nil
        }
        return switch selection {
        case .map, .capturePeriod, .photos, .recentlyDeleted, .allFiles:
            true
        // A keyword no photo has any more still lists, empty, until another is picked.
        case .keyword:
            true
        case let .photosAlbum(id):
            photosAlbums.album(id: id) != nil ? true : photosAlbums.isPending ? nil : false
        case let .photosAlbumFolder(id):
            photosAlbums.folder(id: id) != nil ? true : photosAlbums.isPending ? nil : false
        case let .folder(id), let .subfolder(id, _):
            isLoaded ? folders.contains { $0.id == id } : nil
        case let .filterPreset(id):
            isLoaded ? filterPresets.preset(id: id) != nil : nil
        case let .device(id):
            cameras.source(id: id) != nil
        case let .importRecord(id):
            isLoaded ? cameras.history?.record(id: id) != nil : nil
        }
    }
}
