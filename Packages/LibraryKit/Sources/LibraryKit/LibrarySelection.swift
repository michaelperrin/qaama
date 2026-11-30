import Foundation

/// Which library the sidebar shows in the detail column.
public nonisolated enum LibrarySelection: Hashable, Codable, Sendable {
    /// The map of the Photos library and every folder together.
    case map
    case photos
    case photosAlbum(PhotosAlbum.ID)
    /// The photos of the Photos library deleted in Qaama.
    case recentlyDeleted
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
        case .map, .photos, .photosAlbum, .folder, .subfolder, .filterPreset, .importRecord: true
        case .recentlyDeleted, .device: false
        }
    }
}

/// The library the window showed last, kept in the preferences so the app opens on it again.
///
/// In the preferences rather than in the system's own window restoration, which forgets it when
/// "Close windows when quitting an application" is on, as it is by default.
public nonisolated struct LastLibrary {
    static let key = "lastLibrary"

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
}

public extension LibraryCatalog {
    /// Whether the library an entry of the sidebar names is there to be shown. Nil while what
    /// tells it is still being read (the folders and presets saved, the albums of the Photos
    /// library), as when the app opens on the library it was left on.
    ///
    /// A subdirectory is as its folder: whether it still exists takes a scan of the folder.
    func holds(_ selection: LibrarySelection) -> Bool? {
        switch selection {
        case .map, .photos, .recentlyDeleted:
            true
        case let .photosAlbum(id):
            photosAlbums.album(id: id) != nil ? true : photosAlbums.isPending ? nil : false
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
