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
    /// The photos deleted in Qaama, and the version of `PhotosTrash` they were read at.
    var trash: Set<String> = []
    var trashVersion = 0
    /// True to list the deleted photos instead of leaving them out.
    var listsTrash = false

    func fetch() -> PHFetchResult<PHAsset> {
        // Nothing can match (no RAW, no search result): an empty identifier list is a predicate PhotoKit
        // has no reason to accept, so ask for no asset instead.
        guard let predicate = PhotosFetchPredicate.make(query: query, native: native, index: index, indexMatches: indexMatches,
                                                        trash: trash, listsTrash: listsTrash)
        else {
            return PHAsset.fetchAssets(withLocalIdentifiers: [], options: nil)
        }
        let options = PHFetchOptions()
        options.sortDescriptors = sortDescriptors
        options.predicate = predicate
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
