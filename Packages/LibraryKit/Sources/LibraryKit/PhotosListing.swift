import Foundation
import Photos

/// Everything a listing of the Photos library depends on, as values: the fetch can then run off the main
/// actor. It must for a search or a place, whose identifier list makes PhotoKit slower as it grows (measured: 40 ms
/// for a few matches, 100 ms for 15,000, 200 ms for 52,000 of 74,000 photos).
nonisolated struct PhotosListing: Sendable {
    var query: LibraryQuery
    /// The native filters and sorts PhotoKit accepts on this system.
    var native: Set<QueryCapability>
    /// The index answers to filter with; nil when the source has no index.
    var index: PhotosIndexSnapshot?
    /// The assets the index found for the search text and the place filter; nil when neither is asked.
    var indexMatches: [String]?
    /// Local identifier of the album to list; nil for the whole library.
    var albumID: String?
    /// Local identifier of a folder of albums whose albums, at any depth, are listed together; nil
    /// for an album or the whole library.
    var folderID: String?
    /// The photos deleted in Qaama, and the version of `PhotosTrash` they were read at.
    var trash: Set<String> = []
    var trashVersion = 0
    /// True to list the deleted photos instead of leaving them out.
    var listsTrash = false

    func fetch() -> PHFetchResult<PHAsset> {
        fetchScoped().assets
    }

    /// The photos listed, and for a folder of albums what they were gathered from: what to watch for
    /// photos added to its albums or albums moved in or out of it, which the listing itself, made of
    /// identifiers, never tells.
    func fetchScoped() -> (assets: PHFetchResult<PHAsset>, members: PhotosFolderMembers?) {
        guard let folderID else {
            return (fetch(within: nil), nil)
        }
        let members = PhotosFolderMembers.read(folderID: folderID)
        return (fetch(within: members.assetIDs), members)
    }

    /// `within`: the only photos that may be listed, those of a folder's albums; nil for no such bound.
    private func fetch(within: [String]?) -> PHFetchResult<PHAsset> {
        // Nothing can match (no RAW, no search result): an empty identifier list is a predicate PhotoKit
        // has no reason to accept, so ask for no asset instead.
        guard let predicate = PhotosFetchPredicate.make(query: query, native: native, index: index, indexMatches: indexMatches,
                                                        trash: trash, listsTrash: listsTrash)
        else {
            return PHAsset.fetchAssets(withLocalIdentifiers: [], options: nil)
        }
        let options = PHFetchOptions()
        options.sortDescriptors = sortDescriptors
        // PhotoKit lists no folder of albums: the photos of its albums are named instead, as a search's are.
        if let within {
            guard !within.isEmpty else { return PHAsset.fetchAssets(withLocalIdentifiers: [], options: nil) }
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, NSPredicate(format: "localIdentifier IN %@", within)])
        } else {
            options.predicate = predicate
        }
        if let albumID, let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject {
            return PHAsset.fetchAssets(in: collection, options: options)
        }
        return PHAsset.fetchAssets(with: options)
    }

    /// The query's sort in PhotoKit's terms.
    private var sortDescriptors: [NSSortDescriptor] {
        switch query.sort {
        case .rating where native.contains(.sortByRating):
            [NSSortDescriptor(key: "rating", ascending: query.ascending), NSSortDescriptor(key: "creationDate", ascending: false)]
        case .modificationDate:
            [NSSortDescriptor(key: "modificationDate", ascending: query.ascending)]
        default:
            [NSSortDescriptor(key: "creationDate", ascending: query.ascending)]
        }
    }
}

/// The albums under a folder of albums, at any depth, and their photos, read for one listing.
///
/// Kept by the source to tell when the listing must be made again: a photo added to or removed from
/// one of the albums, an album or a folder moved in or out.
nonisolated struct PhotosFolderMembers: @unchecked Sendable {
    // Unchecked: PhotoKit documents fetch results as safe to read from any thread, and these are
    // only handed once from the listing's task to the source, which then only reads them.
    /// The contents of the folder and of every folder under it.
    let collections: [PHFetchResult<PHCollection>]
    /// The photos of every album under the folder.
    let albums: [PHFetchResult<PHAsset>]
    /// Every photo of those albums, each once.
    let assetIDs: [String]

    /// What the folder holds now; nothing when it is gone.
    static func read(folderID: String) -> PhotosFolderMembers {
        var collections: [PHFetchResult<PHCollection>] = []
        var albums: [PHFetchResult<PHAsset>] = []
        var ids = Set<String>()
        func visit(_ list: PHCollectionList) {
            let children = PHCollectionList.fetchCollections(in: list, options: nil)
            collections.append(children)
            children.enumerateObjects { collection, _, _ in
                if let album = collection as? PHAssetCollection {
                    let photos = PHAsset.fetchAssets(in: album, options: nil)
                    albums.append(photos)
                    ids.formUnion(PhotoKitIndexLibrary.identifiers(of: photos))
                } else if let folder = collection as? PHCollectionList {
                    visit(folder)
                }
            }
        }
        if let folder = PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [folderID], options: nil).firstObject {
            visit(folder)
        }
        return PhotosFolderMembers(collections: collections, albums: albums, assetIDs: Array(ids))
    }

    /// Whether a change of the library adds photos to the folder or takes some out of it. A photo of
    /// its albums edited or rated changes the listing itself, which tells by its own details.
    func areChanged(by change: PHChange) -> Bool {
        if collections.contains(where: { change.changeDetails(for: $0) != nil }) {
            return true
        }
        return albums.contains { result in
            guard let details = change.changeDetails(for: result) else { return false }
            return !details.hasIncrementalChanges || !details.insertedObjects.isEmpty || !details.removedObjects.isEmpty
        }
    }
}

/// Numbers the listings a source starts, so that only the latest one is applied: PhotoKit lists off
/// the main actor, and a listing started earlier (a search, a refetch after a deletion) may come back
/// after one started later.
nonisolated struct ListingGate: Sendable {
    private(set) var latest = 0

    /// The ticket of a new listing; it outdates every ticket issued before.
    mutating func issue() -> Int {
        latest += 1
        return latest
    }

    /// Whether the listing holding `ticket` is still the latest started.
    func admits(_ ticket: Int) -> Bool {
        ticket == latest
    }
}

/// Resolves identifiers against a cache, asking for every missing one in a single call: PhotoKit
/// costs a few ms per fetch whatever the number of identifiers it is given.
nonisolated enum BatchLookup {
    /// The values for `ids`, in their order and each once; identifiers `fetch` doesn't know are left
    /// out. `fetch` is called at most once, with the identifiers the cache lacks, and what it finds is
    /// added to the cache.
    static func resolve<ID: Hashable, Value>(_ ids: some Sequence<ID>, cache: inout [ID: Value],
                                             fetch: ([ID]) -> [ID: Value]) -> [Value]
    {
        var seen = Set<ID>()
        let unique = ids.filter { seen.insert($0).inserted }
        let missing = unique.filter { cache[$0] == nil }
        if !missing.isEmpty {
            cache.merge(fetch(missing)) { _, fetched in fetched }
        }
        return unique.compactMap { cache[$0] }
    }
}
