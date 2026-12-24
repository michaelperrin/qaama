import AVFoundation
import CoreGraphics
import Foundation
import ImageIOKit
import Observation
import OSLog

/// Several sources shown on one map: every photo of the Photos library and of the folders, where it
/// was taken, whichever library holds it.
///
/// It holds no photo itself, and lists none until a group is picked on the map
/// (`LibraryQuery.onlyAssetIDs`), a period is opened under Dates (`LibraryQuery.capturePeriod`) or a
/// keyword under Keywords (`LibraryQuery.keywordScope`), unless it `listsEverything` (All Files, the
/// folders alone, whose dates are in memory): each member then lists its photos of the
/// group, of the period or with the keyword, their listings are woven by
/// date (`ListingMerge`), and everything asked about a photo goes to the member that holds it.
/// Identifiers are the members' own, so a photo is the same photo here and in its library.
///
/// Weaving every photo of every member into one grid was tried and dropped (13/11/2026): it cost a
/// reading of the whole Photos library's dates at each opening and each change (1.3 s for 74,000
/// photos), for a grid that could only offer what every member can do.
///
/// The members must be this library's own instances: it sets their query. In the grid of a group,
/// only what every member can do is offered (a flag exists in folders, not in Photos), and only
/// the orders that weave: by capture date or by modification date.
@Observable
public final class CombinedLibrarySource: LibrarySource {
    public let displayName: String
    /// Lists every photo of its members without a group, a period or keywords: for members whose
    /// dates cost nothing to read (folders, from the catalog), never the Photos library.
    public let listsEverything: Bool
    /// The photos of the group picked on the map; empty without one.
    public private(set) var assets: AssetCollection = .empty
    public private(set) var timeline: DateTimeline?
    /// The period `assets` lists, which lags behind the query's while the next one is woven.
    public private(set) var listedPeriod: Range<Date>?
    /// The keywords `assets` lists the photos of, which lag behind the query's as the period does.
    public private(set) var listedKeywords: Set<String>?
    /// The query `assets` was woven for, from members that had all applied it.
    private var wovenQuery = LibraryQuery.default
    /// Duration of the last weaving, reading the members' dates included.
    /// True once the members are listed.
    public private(set) var isLoaded = false

    /// The sources shown together, asked in this order which one holds a photo: those that answer
    /// from memory come first.
    public private(set) var members: [any LibrarySource]

    public var query = LibraryQuery.default {
        didSet {
            guard query != oldValue else { return }
            applyQuery(to: members)
            scheduleWeave()
        }
    }

    /// Run before the members are loaded, and again when they change: the owner's chance to start
    /// what they rely on (the scan of the folders).
    @ObservationIgnored public var prepare: (() async -> Void)?

    /// The weaving `assets` shows, and the members' listings it was made from: a member whose listing
    /// has changed since still answers for the rows on screen until the next weaving is ready.
    @ObservationIgnored private var merge = ListingMerge()
    @ObservationIgnored private var woven: [AssetCollection] = []
    /// The member holding each photo asked about so far.
    @ObservationIgnored private var owners: [LibraryAsset.ID: Int] = [:]
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var weaving: Task<Void, Never>?
    /// Number of the weaving asked last: an older one still running is dropped.
    @ObservationIgnored private var generation = 0
    /// Bumped with the members, for the map: their own versions say nothing of a member that left.
    private var membersVersion = 0
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "CombinedLibrarySource")

    public init(displayName: String, members: [any LibrarySource] = [], listsEverything: Bool = false) {
        self.displayName = displayName
        self.members = members
        self.listsEverything = listsEverything
        applyQuery(to: members)
    }

    isolated deinit {
        weaving?.cancel()
    }

    // MARK: - Members

    /// Replaces the members (a folder was added or removed). New ones are loaded when the library
    /// already is.
    public func setMembers(_ members: [any LibrarySource]) {
        logger.notice("\(self.displayName, privacy: .public): members \(members.map(\.displayName).joined(separator: ", "), privacy: .public), started \(self.isStarted)")
        self.members = members
        owners = [:]
        membersVersion += 1
        applyQuery(to: members)
        guard isStarted else { return }
        Task { [weak self] in
            await self?.loadMembers()
            self?.scheduleWeave()
        }
    }

    public func load() async {
        guard !isStarted else { return }
        isStarted = true
        await loadMembers()
        follow()
        await weave(number: nextGeneration())
    }

    private func loadMembers() async {
        await prepare?()
        for member in members {
            await member.load()
        }
    }

    /// A member's query is this library's, but for what belongs to one source (a folder's
    /// subdirectory) and for the period, which a member is asked as dates: both spans at once when
    /// the Filter panel asks dates too, which is nothing when they don't meet.
    private func applyQuery(to members: [any LibrarySource]) {
        var shared = query
        shared.folderPath = nil
        if let period = shared.capturePeriod {
            shared.filters.captureDates = shared.filters.captureDates.map { $0.clamped(to: period) } ?? period
            shared.capturePeriod = nil
        }
        for member in members where member.query != shared {
            member.query = shared
        }
    }

    /// Weaves again whenever a member's listing changes: photos added, a filter applied, headers read.
    private func follow() {
        withObservationTracking {
            for member in members {
                _ = member.assets
                // A member can be done with a query without listing anything anew.
                _ = member.isApplyingQuery
            }
            _ = members.count
        } onChange: { [weak self] in
            Task { @MainActor in self?.membersChanged() }
        }
    }

    private func membersChanged() {
        scheduleWeave()
        follow()
    }

    // MARK: - Weaving

    private func nextGeneration() -> Int {
        generation += 1
        return generation
    }

    private func scheduleWeave() {
        guard isStarted else { return }
        let number = nextGeneration()
        weaving = Task { [weak self] in await self?.weave(number: number) }
    }

    /// Whether there is something to list: everything, a group, a period or keywords.
    private var isScoped: Bool {
        listsEverything || query.onlyAssetIDs != nil || query.capturePeriod != nil || query.keywordScope != nil
    }

    /// Reads the dates of every member's listing of the group or the period, weaves them off the
    /// main actor and publishes the result, unless a newer weaving was asked meanwhile. The listing
    /// in place stays until then. Without either there is nothing to list, and nothing is read.
    private func weave(number: Int) async {
        guard isScoped else {
            if !merge.entries.isEmpty {
                merge = ListingMerge()
                woven = []
                assets = .empty
                timeline = nil
            }
            listedPeriod = nil
            listedKeywords = nil
            if wovenQuery != query {
                wovenQuery = query
            }
            isLoaded = true
            return
        }
        let query = query
        // Told before anything is read: a member done with the query while this weaving is made
        // leaves the rows read here those of the query before, and its change weaves again.
        let areCurrent = !members.contains { $0.isApplyingQuery }
        let period = query.capturePeriod
        let keywords = query.keywordScope
        let clock = ContinuousClock()
        let start = clock.now
        let members = members
        var dates: [[Date?]] = []
        for member in members {
            await dates.append(member.listingDates())
            guard number == generation else { return }
        }
        let listings = members.map(\.assets)
        // A member moved on while its dates were read: its change asked for another weaving.
        guard zip(listings, dates).allSatisfy({ $0.count == $1.count }) else {
            logger.notice("A listing changed while it was read; weaving again")
            return
        }
        let ascending = query.ascending
        let merge = await Task.detached(priority: .userInitiated) { ListingMerge(dates: dates, ascending: ascending) }.value
        // The group was closed while it was being woven.
        guard number == generation, isScoped else { return }

        self.merge = merge
        woven = listings
        let entries = merge.entries
        // The row closure must stay free of side effects: SwiftUI may walk the whole collection.
        assets = AssetCollection(count: entries.count) { index in
            let entry = entries[index]
            return listings[Int(entry.listing)][Int(entry.row)]
        }
        let months = query.sort == .captureDate ? merge.timeline : nil
        if months != timeline {
            timeline = months
        }
        if listedPeriod != period {
            listedPeriod = period
        }
        if listedKeywords != keywords {
            listedKeywords = keywords
        }
        if areCurrent, wovenQuery != query {
            wovenQuery = query
        }
        isLoaded = true
        logger.notice("\(self.displayName, privacy: .public): wove \(entries.count) photos of \(members.count) sources (\(members.map(\.displayName).joined(separator: ", "), privacy: .public)) in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
    }

    // MARK: - Finding a photo's member

    /// The member holding a photo, with its place among the members; nil when none knows it.
    private func owner(of id: LibraryAsset.ID) -> (index: Int, source: any LibrarySource)? {
        if let index = owners[id], members.indices.contains(index) {
            return (index, members[index])
        }
        guard let index = members.firstIndex(where: { $0.asset(id: id) != nil }) else { return nil }
        owners[id] = index
        return (index, members[index])
    }

    private func source(of asset: LibraryAsset) throws -> any LibrarySource {
        guard let owner = owner(of: asset.id) else { throw LibrarySourceError.assetUnavailable }
        return owner.source
    }

    public func wholeLibrary(of asset: LibraryAsset) -> LibrarySelection? {
        owner(of: asset.id)?.source.wholeLibrary(of: asset)
    }

    public func asset(id: LibraryAsset.ID) -> LibraryAsset? {
        owner(of: id)?.source.asset(id: id)
    }

    public func index(of id: LibraryAsset.ID) -> Int? {
        guard let owner = owner(of: id), let row = owner.source.index(of: id) else { return nil }
        return merge.position(listing: owner.index, row: row)
    }

    // MARK: - What the library can do

    /// What every member can store: a decision one of them can't keep isn't offered. Nor moving
    /// photos to a new folder, nor adding files, which would have no folder to go to.
    public var capabilities: Set<LibraryCapability> {
        members.dropFirst().reduce(members.first?.capabilities ?? []) { $0.intersection($1.capabilities) }
            .subtracting([.moving, .adding])
    }

    /// The filters every member honors. No other order than the two by date: listings sorted by
    /// rating or by name don't weave into one.
    public var queryCapabilities: Set<QueryCapability> {
        members.dropFirst().reduce(members.first?.queryCapabilities ?? []) { $0.intersection($1.queryCapabilities) }
            .subtracting([.sortByRating, .sortByFileName])
    }

    public var indexingProgress: IndexingProgress? {
        members.lazy.compactMap(\.indexingProgress).first
    }

    public var indexingNotice: String? {
        members.lazy.compactMap(\.indexingNotice).first
    }

    /// Until the weaving that follows the members' own listings: a row asked for before it would be
    /// one of the listing in place.
    public var isApplyingQuery: Bool {
        isStarted && wovenQuery != query || members.contains { $0.isApplyingQuery }
    }

    // MARK: - Places

    public var hasPlaces: Bool {
        members.contains { $0.hasPlaces }
    }

    public var videoCount: Int {
        assets.isEmpty ? 0 : members.reduce(0) { $0 + $1.videoCount }
    }

    public var placesVersion: Int {
        members.reduce(membersVersion) { $0 &+ $1.placesVersion }
    }

    public func locatedAssets() async -> [LocatedAsset] {
        var located: [LocatedAsset] = []
        for member in members where member.hasPlaces {
            await located.append(contentsOf: member.locatedAssets())
        }
        return located
    }

    public func cameraChoices() async -> CameraChoices {
        var choices = CameraChoices()
        for member in members {
            choices = await choices.merged(with: member.cameraChoices())
        }
        return choices
    }

    // MARK: - One photo, asked of its member

    public func thumbnail(for asset: LibraryAsset, pixelSize: CGSize, fit: ThumbnailFit) async -> CGImage? {
        await owner(of: asset.id)?.source.thumbnail(for: asset, pixelSize: pixelSize, fit: fit)
    }

    public func fullSizeImage(for asset: LibraryAsset) async -> CGImage? {
        await owner(of: asset.id)?.source.fullSizeImage(for: asset)
    }

    public func playerItem(for asset: LibraryAsset) async -> AVPlayerItem? {
        await owner(of: asset.id)?.source.playerItem(for: asset)
    }

    public func setFavorite(_ isFavorite: Bool, for asset: LibraryAsset) async throws {
        try await source(of: asset).setFavorite(isFavorite, for: asset)
    }

    public func setRating(_ rating: Int, for asset: LibraryAsset) async throws {
        try await source(of: asset).setRating(rating, for: asset)
    }

    public func setFlag(_ flag: ItemFlag, for asset: LibraryAsset) async throws {
        try await source(of: asset).setFlag(flag, for: asset)
    }

    public func setKeywords(_ keywords: [String], for asset: LibraryAsset) async throws {
        try await source(of: asset).setKeywords(keywords, for: asset)
    }

    public func keywords(for asset: LibraryAsset) async -> [String] {
        await owner(of: asset.id)?.source.keywords(for: asset) ?? asset.keywords
    }

    public func recipeData(for asset: LibraryAsset) async -> Data? {
        await owner(of: asset.id)?.source.recipeData(for: asset)
    }

    public func snapshotData(for asset: LibraryAsset) async throws -> Data? {
        try await source(of: asset).snapshotData(for: asset)
    }

    public func saveSnapshotData(_ data: Data?, for asset: LibraryAsset) async throws {
        try await source(of: asset).saveSnapshotData(data, for: asset)
    }

    public func captureDate(for asset: LibraryAsset) -> Date? {
        owner(of: asset.id)?.source.captureDate(for: asset) ?? asset.creationDate
    }

    public func setCaptureDate(_ date: Date?, for asset: LibraryAsset) async throws {
        try await source(of: asset).setCaptureDate(date, for: asset)
    }

    public func location(for asset: LibraryAsset) -> GeoCoordinate? {
        owner(of: asset.id)?.source.location(for: asset) ?? asset.location
    }

    public func setLocation(_ location: GeoCoordinate?, for asset: LibraryAsset) async throws {
        try await source(of: asset).setLocation(location, for: asset)
    }

    /// Each member writes its own photos in one call, so a member that writes in batches does so here too.
    public func write(_ changes: [AssetChangeRequest]) async -> [Int: any Error] {
        var failures: [Int: any Error] = [:]
        var positions: [Int: [Int]] = [:]
        for (index, request) in changes.enumerated() {
            guard let owner = owner(of: request.asset.id) else {
                failures[index] = LibrarySourceError.assetUnavailable
                continue
            }
            positions[owner.index, default: []].append(index)
        }
        for (member, indices) in positions.sorted(by: { $0.key < $1.key }) {
            let failed = await members[member].write(indices.map { changes[$0] })
            for (position, error) in failed {
                failures[indices[position]] = error
            }
        }
        return failures
    }

    public func originalLocation(for asset: LibraryAsset) -> OriginalLocation? {
        owner(of: asset.id)?.source.originalLocation(for: asset)
    }

    /// Each member deletes its own photos, and registers its own undo. False when no member deleted any.
    @discardableResult
    public func delete(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> Bool {
        let shares = try shares(of: assets)
        var deleted = false
        for share in shares {
            deleted = try await share.source.delete(share.assets, undoManager: undoManager) || deleted
        }
        return deleted
    }

    /// What the members that need a confirmation say; nil when none does.
    public func deletionNotice(for assets: [LibraryAsset]) -> String? {
        var notices: [String] = []
        for share in (try? shares(of: assets)) ?? [] {
            if let notice = share.source.deletionNotice(for: share.assets), !notices.contains(notice) {
                notices.append(notice)
            }
        }
        return notices.isEmpty ? nil : notices.joined(separator: " ")
    }

    public func duplicate(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws {
        for share in try shares(of: assets) {
            try await share.source.duplicate(share.assets, undoManager: undoManager)
        }
    }

    public func duplicate(_ asset: LibraryAsset, with edit: EditingOutput, undoManager: UndoManager?) async throws {
        try await source(of: asset).duplicate(asset, with: edit, undoManager: undoManager)
    }

    public func hasCameraJPEG(for asset: LibraryAsset) async -> Bool {
        await owner(of: asset.id)?.source.hasCameraJPEG(for: asset) ?? false
    }

    public func conversionNotice(for assets: [LibraryAsset]) -> String {
        ((try? shares(of: assets)) ?? []).map { $0.source.conversionNotice(for: $0.assets) }.joined(separator: " ")
    }

    public func isRAWPair(_ asset: LibraryAsset) -> Bool {
        owner(of: asset.id)?.source.isRAWPair(asset) ?? false
    }

    public func keepRAWNotice(for assets: [LibraryAsset]) -> String {
        ((try? shares(of: assets)) ?? []).map { $0.source.keepRAWNotice(for: $0.assets) }.joined(separator: " ")
    }

    public func keepOnlyRAW(_ assets: [LibraryAsset], undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        try await gatherFailures(of: assets) { source, share in try await source.keepOnlyRAW(share, undoManager: undoManager) }
    }

    /// Each member converts its own photos, and registers its own undo.
    public func convertToJPEG(_ conversions: [JPEGConversion], named actionName: String, undoManager: UndoManager?) async throws -> [LibraryAsset.ID: any Error] {
        let byID = Dictionary(conversions.map { ($0.asset.id, $0) }) { first, _ in first }
        return try await gatherFailures(of: conversions.map(\.asset)) { source, share in
            try await source.convertToJPEG(share.compactMap { byID[$0.id] }, named: actionName, undoManager: undoManager)
        }
    }

    /// Has each member change its own photos; a member that fails leaves the others to theirs.
    private func gatherFailures(of assets: [LibraryAsset],
                                _ change: @MainActor (any LibrarySource, [LibraryAsset]) async throws -> [LibraryAsset.ID: any Error]) async throws -> [LibraryAsset.ID: any Error]
    {
        var failures: [LibraryAsset.ID: any Error] = [:]
        for share in try shares(of: assets) {
            do {
                try await failures.merge(change(share.source, share.assets)) { first, _ in first }
            } catch {
                for asset in share.assets {
                    failures[asset.id] = error
                }
            }
        }
        return failures
    }

    /// The photos sorted by the member holding them, in the members' order. Throws when a photo is
    /// no member's.
    private func shares(of assets: [LibraryAsset]) throws -> [(source: any LibrarySource, assets: [LibraryAsset])] {
        var byMember: [Int: [LibraryAsset]] = [:]
        for asset in assets {
            guard let owner = owner(of: asset.id) else { throw LibrarySourceError.assetUnavailable }
            byMember[owner.index, default: []].append(asset)
        }
        return byMember.keys.sorted().map { (members[$0], byMember[$0] ?? []) }
    }

    public func editingInput(for asset: LibraryAsset) async throws -> EditingInput {
        try await source(of: asset).editingInput(for: asset)
    }

    public func saveEdit(_ output: EditingOutput, for asset: LibraryAsset) async throws {
        try await source(of: asset).saveEdit(output, for: asset)
    }

    public func endEditing(_ asset: LibraryAsset) {
        owner(of: asset.id)?.source.endEditing(asset)
    }

    public func prioritize(_ asset: LibraryAsset) {
        owner(of: asset.id)?.source.prioritize(asset)
    }

    public func resourceInfo(for asset: LibraryAsset) async -> AssetResourceInfo {
        await owner(of: asset.id)?.source.resourceInfo(for: asset) ?? AssetResourceInfo(asset)
    }

    public func details(for asset: LibraryAsset, allowingDownload: Bool) async -> AssetDetails {
        await owner(of: asset.id)?.source.details(for: asset, allowingDownload: allowingDownload) ?? AssetDetails(asset)
    }

    public func hasAlbums(for asset: LibraryAsset) -> Bool {
        owner(of: asset.id)?.source.hasAlbums(for: asset) ?? false
    }

    public func albumIDs(containing asset: LibraryAsset) async -> [String] {
        await owner(of: asset.id)?.source.albumIDs(containing: asset) ?? []
    }

    /// Answers for the photos of members that have files; `hasFileURLs` is true only when every
    /// member has them (All Files), which its members are for its whole life.
    public var hasFileURLs: Bool {
        members.allSatisfy(\.hasFileURLs)
    }

    public func fileURL(for asset: LibraryAsset) -> URL? {
        owner(of: asset.id)?.source.fileURL(for: asset)
    }

    public func originalFileName(for asset: LibraryAsset) -> String? {
        owner(of: asset.id)?.source.originalFileName(for: asset)
    }

    public func writeOriginalFiles(of asset: LibraryAsset, into directory: URL) async throws -> [URL] {
        guard let member = owner(of: asset.id)?.source else { throw LibrarySourceError.assetUnavailable }
        return try await member.writeOriginalFiles(of: asset, into: directory)
    }

    public func writeOriginal(of asset: LibraryAsset, into directory: URL) async throws -> URL {
        guard let member = owner(of: asset.id)?.source else { throw LibrarySourceError.assetUnavailable }
        return try await member.writeOriginal(of: asset, into: directory)
    }

    /// The member whose photo is at `index` warms its own thumbnails around it: the rows near it in
    /// the merged listing are mostly its neighbors.
    public func prefetchThumbnails(around index: Int, pixelSize: CGSize, fit: ThumbnailFit) {
        guard merge.entries.indices.contains(index) else { return }
        let entry = merge.entries[index]
        guard members.indices.contains(Int(entry.listing)) else { return }
        members[Int(entry.listing)].prefetchThumbnails(around: Int(entry.row), pixelSize: pixelSize, fit: fit)
    }

    /// Waits for the weavings asked so far; for tests.
    func waitUntilWoven() async {
        var seen = -1
        while seen != generation {
            seen = generation
            await weaving?.value
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}
