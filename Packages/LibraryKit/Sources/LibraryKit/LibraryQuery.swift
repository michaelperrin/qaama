import Foundation

/// How a source sorts and filters its photos. Sources apply what they support (see
/// `LibrarySource.queryCapabilities`) and ignore the rest.
public nonisolated struct LibraryQuery: Hashable, Sendable {
    public enum Sort: String, CaseIterable, Sendable {
        case captureDate
        case modificationDate
        case rating
        case fileName

        /// Sorted by one of the photo's dates.
        public var isChronological: Bool {
            self == .captureDate || self == .modificationDate
        }
    }

    public var sort: Sort = .captureDate
    /// Newest first by default; file names sort ascending by default when chosen.
    public var ascending = false
    /// What a photo must be to be listed. The Filter panel writes them (`LibraryFilterPanels`).
    public var filters = LibraryFilters()
    /// Matches file names and keywords.
    public var searchText = ""
    /// Restricts a folder source to one of its subdirectories (relative path); nil means the whole folder.
    /// A scope, not a filter: `isUnfiltered` ignores it and "clear filters" keeps it.
    public var folderPath: String?
    /// RAW + JPEG pairs show as one photo (the RAW) unless the JPEG twins are asked for. Not a filter.
    public var includesPairedJPEGs = false
    /// Restricts the listing to these photos: a group picked on the map. A scope like `folderPath`,
    /// not a filter. The sources that put their photos on a map (`LibrarySource.hasPlaces`) honor it.
    /// The catalog's SQL doesn't: `FolderLibrarySource` applies it to what the catalog delivers.
    public var onlyAssetIDs: Set<LibraryAsset.ID>?
    /// Restricts the listing to these photos for as long as the source is used: the photos of an
    /// import, shown through a source of their own. A scope too, but not the map's: nothing in
    /// the interface lifts it, and a group picked on the map is cut out of it.
    public var fixedAssetIDs: Set<LibraryAsset.ID>?
    /// Restricts the listing to the photos taken in this span: a period opened under Dates. A scope
    /// too, not a filter: the Filter panel's dates narrow it further, and "clear filters" keeps it.
    /// `CombinedLibrarySource` honors it, asking its members for the photos of both spans.
    public var capturePeriod: Range<Date>?
    /// Restricts the listing to the photos given one of these keywords: a keyword opened under
    /// Keywords, with those under it. Compared without case or accents (`SearchText.fold`). A scope
    /// too, as `capturePeriod` is: `CombinedLibrarySource` hands it to its members, which honor it,
    /// and "clear filters" keeps it. An empty set lists nothing.
    public var keywordScope: Set<String>?

    public init() {}

    /// The photos both scopes leave, or nil when neither restricts the listing.
    public var scopedAssetIDs: Set<LibraryAsset.ID>? {
        guard let fixedAssetIDs else { return onlyAssetIDs }
        return onlyAssetIDs.map { $0.intersection(fixedAssetIDs) } ?? fixedAssetIDs
    }

    public static let `default` = LibraryQuery()

    /// True when the listing is by date with the newest photos last: the grid then opens at its end.
    public var listsNewestLast: Bool {
        ascending && sort.isChronological
    }

    /// The same query with its dates in this order; a sort that isn't by date keeps its own.
    public func ordered(_ order: ChronologicalOrder) -> LibraryQuery {
        guard sort.isChronological else { return self }
        var ordered = self
        ordered.ascending = order == .oldestFirst
        return ordered
    }

    /// True when no filter is active (sorting doesn't count).
    public var isUnfiltered: Bool {
        filters.isEmpty && searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// True when something the user chose hides photos of the library shown: a filter, a search, or
    /// a group picked on the map. The other scopes are what the library is, not a choice made in it.
    public var isNarrowed: Bool {
        !isUnfiltered || onlyAssetIDs != nil
    }

    /// The same listing without its filters: the sort and the scopes stay.
    public var clearingFilters: LibraryQuery {
        var cleared = LibraryQuery()
        cleared.sort = sort
        cleared.ascending = ascending
        cleared.folderPath = folderPath
        cleared.includesPairedJPEGs = includesPairedJPEGs
        cleared.onlyAssetIDs = onlyAssetIDs
        cleared.fixedAssetIDs = fixedAssetIDs
        cleared.capturePeriod = capturePeriod
        cleared.keywordScope = keywordScope
        return cleared
    }

    /// In-memory evaluation, for sources that hold their assets in an array (and for tests).
    public func matches(_ asset: LibraryAsset) -> Bool {
        if let scopedAssetIDs, !scopedAssetIDs.contains(asset.id) {
            return false
        }
        guard filters.matches(asset) else { return false }
        if let keywordScope {
            let folded = Set(keywordScope.map(SearchText.fold))
            guard asset.keywords.contains(where: { folded.contains(SearchText.fold($0)) }) else { return false }
        }
        // These sources have no file name: the identifier stands in for it.
        return SearchText.matches(searchText, in: asset.keywords + [asset.id])
    }

    /// In-memory ordering, for the same sources.
    public func areInIncreasingOrder(_ lhs: LibraryAsset, _ rhs: LibraryAsset) -> Bool {
        let result: Bool = switch sort {
        case .captureDate: (lhs.creationDate ?? .distantPast) < (rhs.creationDate ?? .distantPast)
        case .modificationDate: (lhs.modificationDate ?? .distantPast) < (rhs.modificationDate ?? .distantPast)
        case .rating: lhs.rating < rhs.rating
        case .fileName: lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
        }
        return ascending ? result : !result
    }
}

/// Where the newest photos of a listing by date are, chosen in Settings for every library: first,
/// at the top of the grid, or last, at its bottom as in Photos. The Sort menu of a library can
/// still turn its own the other way.
public nonisolated enum ChronologicalOrder: String, CaseIterable, Sendable {
    case newestFirst
    case oldestFirst
}

/// Which parts of a `LibraryQuery` a source honors.
public nonisolated enum QueryCapability: Sendable, Hashable {
    case sortByRating
    case sortByFileName
    case rating
    case flag
    case edited
    /// Photos of some kinds of file (`PhotoFileType`).
    case fileType
    /// Photos taken with some cameras and lenses, and some apertures, shutter speeds and ISO speeds.
    case cameraSettings
    /// RAW + JPEG pairs exist as two photos here, so the JPEG twins can be hidden or shown.
    case pairedJPEGs
    case favorite
    /// Photos taken between two dates.
    case captureDates
    /// Photos taken within a distance of a place.
    case place
    /// Photos whose long or short edge is at least or at most some pixels.
    case pixelSize
    /// Photos of at least or at most some millions of pixels.
    case megapixels
    /// Photos taller than wide, wider than tall, or square.
    case orientation
    /// Photos alone or videos alone, where the library lists both.
    case mediaKind
    case search
}
