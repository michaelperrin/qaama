import Foundation
import Observation
import OSLog
import Photos

/// An album of the Photos library, as the sidebar shows it.
public nonisolated struct PhotosAlbum: Hashable, Sendable, Identifiable {
    public enum Kind: Sendable {
        case user
        case favorites
    }

    /// PhotoKit local identifier of the collection.
    public let id: String
    public let title: String
    public let kind: Kind
    /// PhotoKit's estimate; -1 when unknown.
    public let estimatedCount: Int

    public init(id: String, title: String, kind: Kind, estimatedCount: Int) {
        self.id = id
        self.title = title
        self.kind = kind
        self.estimatedCount = estimatedCount
    }
}

/// A folder of albums of the Photos library, shown as the photos of every album under it, at any depth.
public nonisolated struct PhotosAlbumFolder: Hashable, Sendable, Identifiable {
    /// PhotoKit local identifier of the collection list.
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// A node of the user's album hierarchy: an album, or a folder of albums and folders.
public nonisolated enum PhotosAlbumNode: Hashable, Sendable, Identifiable {
    case album(PhotosAlbum)
    case folder(id: String, title: String, children: [PhotosAlbumNode])

    public var id: String {
        switch self {
        case let .album(album): album.id
        case let .folder(id, _, _): id
        }
    }

    public var title: String {
        switch self {
        case let .album(album): album.title
        case let .folder(_, title, _): title
        }
    }

    /// The folder `id` in `nodes`, at any depth, with every album and folder in it: their
    /// identifiers (the folder's own included) and how many albums. Nil when it isn't there.
    public static func folderContents(_ id: String, in nodes: [PhotosAlbumNode]) -> (ids: Set<String>, albumCount: Int)? {
        for node in nodes {
            guard case let .folder(folderID, _, children) = node else { continue }
            if folderID == id {
                var ids: Set<String> = [id]
                var albums = 0
                func visit(_ nodes: [PhotosAlbumNode]) {
                    for node in nodes {
                        ids.insert(node.id)
                        if case let .folder(_, _, inner) = node {
                            visit(inner)
                        } else {
                            albums += 1
                        }
                    }
                }
                visit(children)
                return (ids, albums)
            }
            if let found = folderContents(id, in: children) {
                return found
            }
        }
        return nil
    }

    /// Nil for albums, so `OutlineGroup` treats them as leaves.
    public var children: [PhotosAlbumNode]? {
        if case let .folder(_, _, children) = self {
            return children
        }
        return nil
    }
}

/// The user's albums in their folder hierarchy, plus the Favorites smart album, kept in sync with
/// the library.
@Observable
public final class PhotosAlbumList {
    /// Every album, flat, for lookups by identifier.
    public private(set) var albums: [PhotosAlbum] = []
    /// The user's folders and albums as Photos organizes them, each folder in the order chosen for
    /// it (`order(in:)`).
    public private(set) var tree: [PhotosAlbumNode] = []
    public private(set) var favorites: PhotosAlbum?
    public private(set) var isLoaded = false
    /// Whether access to the library was refused when the albums were asked for (`request()`).
    public private(set) var isRefused = false
    /// Whether the albums are still to come: until then, an album that isn't listed can't be
    /// told from one that is gone.
    public var isPending: Bool {
        !isLoaded && !isRefused
    }

    /// Bumped when the albums, or the photos they hold, may have changed: what was read about the
    /// albums of a photo is then worth reading again.
    public private(set) var contentVersion = 0

    /// The order chosen for each folder; observed, for the menus that show it.
    private var orders: PhotosAlbumOrders
    /// The tree in the order Photos keeps, which `tree` is sorted from.
    @ObservationIgnored private var photosTree: [PhotosAlbumNode] = []
    /// When each album and folder was last modified, by identifier.
    @ObservationIgnored private var modificationDates: [String: Date] = [:]
    private let defaults: UserDefaults

    /// Every fetch result the tree was built from; a change in any of them rebuilds the tree.
    private var fetchResults: [PHFetchResult<PHCollection>] = []
    private var smartAlbums: PHFetchResult<PHAssetCollection>?
    private var changeRelay: PhotoLibraryChangeRelay?
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotosAlbumList")

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        orders = PhotosAlbumOrders(defaults: defaults)
    }

    /// A hierarchy given in the order of Photos and never read from it, for previews and tests: no
    /// order chosen in the app applies to it, unless its preferences are given.
    public init(tree: [PhotosAlbumNode], modificationDates: [String: Date] = [:], defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? .standard
        let orders = defaults.map(PhotosAlbumOrders.init) ?? PhotosAlbumOrders()
        self.orders = orders
        photosTree = tree
        self.modificationDates = modificationDates
        self.tree = orders.sorted(tree, modified: modificationDates)
        albums = PhotosAlbumSearch.Match.all(in: tree).map(\.album)
    }

    /// Lists the albums; call once access to the library is granted.
    public func load() {
        guard !isLoaded else { return }
        smartAlbums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil)
        rebuild()
        changeRelay = PhotoLibraryChangeRelay { [weak self] change in
            self?.handle(change)
        }
    }

    /// Forgets the albums and stops following them, until `load()` is called again. The orders
    /// chosen stay.
    func unload() {
        changeRelay = nil
        smartAlbums = nil
        fetchResults = []
        photosTree = []
        modificationDates = [:]
        tree = []
        albums = []
        favorites = nil
        isLoaded = false
        isRefused = false
        contentVersion += 1
    }

    /// Lists the albums, asking for access to the library first when the user has not decided:
    /// for a view that shows an album before any view of the Photos library did.
    public func request() async {
        let access = await PhotoLibraryAccess.request()
        if access == .authorized || access == .limited {
            load()
        } else {
            isRefused = true
        }
    }

    /// Lists again right away, after a change Qaama made itself: Photos' own notification only comes
    /// a moment later, and what was just created must be there to be selected.
    public func reload() {
        guard isLoaded else { return }
        rebuild()
    }

    /// Tells that Qaama itself moved photos in or out of an album: Photos' own notification only
    /// comes a moment later, and doesn't promise to name the album.
    public func contentChanged() {
        contentVersion += 1
    }

    /// The order what a folder holds is shown in; nil for the top level.
    public func order(in folderID: String?) -> PhotosAlbumOrder {
        orders[folderID]
    }

    /// Shows what a folder holds (nil: the top level) in another order, kept across launches. The
    /// folders inside keep theirs, and nothing changes in Photos.
    public func setOrder(_ order: PhotosAlbumOrder, in folderID: String?) {
        guard orders[folderID] != order else { return }
        orders[folderID] = order
        orders.save(to: defaults)
        tree = orders.sorted(photosTree, modified: modificationDates)
    }

    /// Gives a folder created again by an undo, under a new identifier, the order chosen for the one
    /// it replaces. Before the albums are listed again.
    func folderReplaced(_ old: String, with new: String) {
        guard orders[old] != .custom else { return }
        orders[new] = orders[old]
        orders[old] = .custom
        orders.save(to: defaults)
    }

    /// One album by identifier, Favorites included.
    public func album(id: PhotosAlbum.ID) -> PhotosAlbum? {
        albums.first { $0.id == id }
    }

    /// One folder of albums by identifier, at any depth.
    public func folder(id: String) -> PhotosAlbumFolder? {
        func find(in nodes: [PhotosAlbumNode]) -> PhotosAlbumFolder? {
            for node in nodes {
                if case let .folder(folderID, title, children) = node {
                    if folderID == id {
                        return PhotosAlbumFolder(id: folderID, title: title)
                    }
                    if let found = find(in: children) {
                        return found
                    }
                }
            }
            return nil
        }
        return find(in: tree)
    }

    private func handle(_ change: PHChange) {
        var changed = false
        if let smartAlbums, let details = change.changeDetails(for: smartAlbums) {
            self.smartAlbums = details.fetchResultAfterChanges
            changed = true
        }
        if fetchResults.contains(where: { change.changeDetails(for: $0) != nil }) {
            changed = true
        }
        if changed {
            rebuild()
        }
    }

    private func rebuild() {
        let clock = ContinuousClock()
        let start = clock.now
        var flat: [PhotosAlbum] = []
        var results: [PHFetchResult<PHCollection>] = []
        var dates: [String: Date] = [:]

        func nodes(of result: PHFetchResult<PHCollection>) -> [PhotosAlbumNode] {
            results.append(result)
            var list: [PhotosAlbumNode] = []
            result.enumerateObjects { collection, _, _ in
                dates[collection.localIdentifier] = collection.modificationDate
                if let album = collection as? PHAssetCollection {
                    let item = PhotosAlbum(id: album.localIdentifier, title: album.localizedTitle ?? "Album",
                                           kind: .user, estimatedCount: album.estimatedAssetCount)
                    flat.append(item)
                    list.append(.album(item))
                } else if let folder = collection as? PHCollectionList {
                    let children = nodes(of: PHCollectionList.fetchCollections(in: folder, options: nil))
                    list.append(.folder(id: folder.localIdentifier, title: folder.localizedTitle ?? "Folder", children: children))
                }
            }
            return list
        }

        // Read in the user's own order, the one albums are moved in, then sorted as chosen here.
        photosTree = nodes(of: PHCollectionList.fetchTopLevelUserCollections(with: nil))
        modificationDates = dates
        tree = orders.sorted(photosTree, modified: dates)
        fetchResults = results
        var favorite: PhotosAlbum?
        smartAlbums?.enumerateObjects { collection, _, _ in
            // Smart albums report NSNotFound as their estimate; counting the favorites is cheap.
            let count = PHAsset.fetchAssets(in: collection, options: nil).count
            favorite = PhotosAlbum(id: collection.localIdentifier, title: collection.localizedTitle ?? "Favorites",
                                   kind: .favorites, estimatedCount: count)
        }
        favorites = favorite
        albums = (favorite.map { [$0] } ?? []) + flat
        isLoaded = true
        contentVersion += 1
        logger.notice("Listed \(flat.count) albums in \(results.count) folders in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
    }
}
