import Foundation
import GRDB
import OSLog

/// The local index of folders and image files: SQLite through GRDB, behind an API expressed in
/// catalog terms so the rest of the code never sees the database.
///
/// The catalog is a cache of what the folders and sidecars say (`docs/catalogue.md`): it can be
/// deleted and rebuilt. Thread-safe; calls can come from any actor.
public final nonisolated class CatalogStore: Sendable {
    /// Shared with the other stores of the catalog file (`PhotosIndexStore`).
    let writer: any DatabaseWriter
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "CatalogStore")

    /// Opens (or creates) the catalog at `url`, applying pending migrations. Throws
    /// `CatalogStoreError.newerSchema`, leaving the file as it is, when a newer build of the app
    /// migrated it further than this one knows.
    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        writer = try DatabasePool(path: url.path(percentEncoded: false), configuration: configuration)
        // Before migrating: in development builds, a migration this build doesn't know counts as
        // a changed schema and erases the whole file (`CatalogSchema`), which a build of another
        // branch then finds empty. Seen when two worktrees ran one after the other.
        if try writer.read({ try CatalogSchema.migrator.hasBeenSuperseded($0) }) {
            throw CatalogStoreError.newerSchema
        }
        try CatalogSchema.migrator.migrate(writer)
    }

    /// Catalog in memory, for tests and previews.
    public static func inMemory() throws -> CatalogStore {
        try CatalogStore(writer: DatabaseQueue())
    }

    /// Default location in the app's Application Support folder.
    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("catalog.sqlite")
    }

    private init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try CatalogSchema.migrator.migrate(writer)
    }

    // MARK: - Folders

    public func folders() async throws -> [CatalogFolder] {
        try await writer.read { db in
            try CatalogFolder.order(Column("displayName")).fetchAll(db)
        }
    }

    public func save(_ folder: CatalogFolder) async throws {
        try await writer.write { db in try folder.save(db) }
    }

    /// Puts back the row of a folder the catalog no longer has (it was erased, or rebuilt), so its
    /// items can be listed again; a row already there is left as it is, its last scan included.
    public func ensure(_ folder: CatalogFolder) async throws {
        try await writer.write { db in
            if try !CatalogFolder.exists(db, key: folder.id) {
                try folder.insert(db)
            }
        }
    }

    /// Removes the folder and, through the schema, every item in it.
    public func deleteFolder(id: UUID) async throws {
        _ = try await writer.write { db in try CatalogFolder.deleteOne(db, key: id) }
    }

    // MARK: - Items

    public func item(id: UUID) async throws -> CatalogItem? {
        try await writer.read { db in try CatalogItem.fetchOne(db, key: id) }
    }

    /// Items of a folder, newest capture first (files without a capture date last).
    /// The items with these identifiers, in no particular order; those not in the catalog are left out.
    public func items(ids: [UUID]) async throws -> [CatalogItem] {
        try await writer.read { db in
            var items: [CatalogItem] = []
            for start in stride(from: 0, to: ids.count, by: 500) {
                try items += CatalogItem.fetchAll(db, keys: ids[start ..< min(start + 500, ids.count)])
            }
            return items
        }
    }

    public func items(inFolder folderID: UUID, includeMissing: Bool = false) async throws -> [CatalogItem] {
        try await writer.read { db in
            var request = CatalogItem.filter(CatalogItem.Col.folderID == folderID)
            if !includeMissing {
                request = request.filter(CatalogItem.Col.isMissing == false)
            }
            return try request
                .order(CatalogItem.Col.captureDate.desc, CatalogItem.Col.contentModified.desc)
                .fetchAll(db)
        }
    }

    public func save(_ item: CatalogItem) async throws {
        try await writer.write { db in try item.save(db) }
    }

    /// Inserts or updates many items in one transaction.
    public func save(_ items: [CatalogItem]) async throws {
        try await writer.write { db in
            for item in items {
                try item.save(db)
            }
        }
    }

    /// Writes the decisions of an item, mirrored from the sidecar just written, and nothing else: the
    /// item was read before the sidecar was, and a scan may have moved its other columns on since.
    public func saveDecisions(of item: CatalogItem) async throws {
        try await writer.write { db in try item.update(db, columns: CatalogItem.decisionColumns) }
    }

    /// The same for many items, in one transaction: observers of the catalog hear of it once.
    public func saveDecisions(of items: [CatalogItem]) async throws {
        guard !items.isEmpty else { return }
        try await writer.write { db in
            for item in items {
                try item.update(db, columns: CatalogItem.decisionColumns)
            }
        }
    }

    /// Writes what the listing phase found (`FolderIndexer`): the file columns of every item, and the
    /// decisions of those whose sidecar it read, `decisionsRead` giving the sidecar date the catalog
    /// held when the scan decided to read it. Decisions written since (that date moved on) are newer
    /// than the sidecar read and stay. An item new to the folder is written whole.
    func saveListing(_ items: [CatalogItem], decisionsRead: [UUID: Date?]) async throws {
        try await writer.write { db in
            for item in items {
                guard let current = try CatalogItem.fetchOne(db, key: item.id), current.folderID == item.folderID else {
                    try item.save(db)
                    continue
                }
                var columns = CatalogItem.fileColumns
                if let basis = decisionsRead[item.id], current.sidecarModified == basis {
                    columns += CatalogItem.decisionColumns
                }
                try item.update(db, columns: columns)
            }
        }
    }

    /// Writes what the metadata phase read of these items (`MetadataIndexer`): header, fingerprint, and
    /// when it was read. An item whose file changed since, or which is gone, is left alone: it still
    /// needs reading, and a later batch does it.
    func saveMetadata(_ items: [CatalogItem]) async throws {
        try await writer.write { db in
            for item in items {
                guard let current = try CatalogItem.fetchOne(db, key: item.id), current.contentModified == item.contentModified else { continue }
                try item.update(db, columns: CatalogItem.headerColumns)
            }
        }
    }

    public func deleteItem(id: UUID) async throws {
        _ = try await writer.write { db in try CatalogItem.deleteOne(db, key: id) }
    }

    // MARK: - Identity lookups (docs/catalogue.md §3)

    public func item(inFolder folderID: UUID, relativePath: String) async throws -> CatalogItem? {
        try await writer.read { db in
            try CatalogItem
                .filter(CatalogItem.Col.folderID == folderID && CatalogItem.Col.relativePath == relativePath)
                .fetchOne(db)
        }
    }

    /// The identifiers of the items at these paths of a folder, missing ones left out, in no
    /// particular order: what an import just copied, once the folder has been listed again.
    public func itemIDs(inFolder folderID: UUID, relativePaths: [String]) async throws -> [UUID] {
        try await writer.read { db in
            var ids: [UUID] = []
            // In batches: SQLite limits the number of values a statement can name.
            for start in stride(from: 0, to: relativePaths.count, by: 500) {
                let batch = Array(relativePaths[start ..< min(start + 500, relativePaths.count)])
                let found = try CatalogItem
                    .filter(CatalogItem.Col.folderID == folderID && batch.contains(CatalogItem.Col.relativePath) && CatalogItem.Col.isMissing == false)
                    .fetchAll(db)
                ids.append(contentsOf: found.map(\.id))
            }
            return ids
        }
    }

    /// Every keyword given to a photo of a folder, each once, in no particular order: what a
    /// keyword field offers to pick from.
    public func allKeywords() async throws -> Set<String> {
        try await writer.read { db in
            var keywords: Set<String> = []
            for json in try String.fetchAll(db, sql: "SELECT DISTINCT keywords FROM item WHERE keywords != '[]'") {
                keywords.formUnion((try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? [])
            }
            return keywords
        }
    }

    public func item(fileIdentifier: Data) async throws -> CatalogItem? {
        try await writer.read { db in
            try CatalogItem.filter(CatalogItem.Col.fileIdentifier == fileIdentifier).fetchOne(db)
        }
    }

    public func item(fingerprint: String) async throws -> CatalogItem? {
        try await writer.read { db in
            try CatalogItem.filter(CatalogItem.Col.fingerprint == fingerprint).fetchOne(db)
        }
    }

    /// Marks as missing every item of the folder whose id is not in `presentIDs`, and clears the
    /// flag on those that are. Returns the ids newly marked missing.
    public func reconcile(folderID: UUID, presentIDs: Set<UUID>, now: Date = .now) async throws -> [UUID] {
        try await writer.write { db in
            let all = try CatalogItem.filter(CatalogItem.Col.folderID == folderID).fetchAll(db)
            var newlyMissing: [UUID] = []
            for var item in all {
                let present = presentIDs.contains(item.id)
                if present, item.isMissing {
                    item.isMissing = false
                    item.missingSince = nil
                    try item.update(db)
                } else if !present, !item.isMissing {
                    item.isMissing = true
                    item.missingSince = now
                    try item.update(db)
                    newlyMissing.append(item.id)
                }
            }
            return newlyMissing
        }
    }

    /// Marks the items at these paths of a folder as missing, without waiting for a scan to find
    /// out: their files were just moved to the Trash. Returns their identifiers.
    @discardableResult
    public func markMissing(inFolder folderID: UUID, relativePaths: [String], now: Date = .now) async throws -> [UUID] {
        try await writer.write { db in
            var marked: [UUID] = []
            for path in relativePaths {
                let found = try CatalogItem
                    .filter(CatalogItem.Col.folderID == folderID && CatalogItem.Col.relativePath == path)
                    .fetchOne(db)
                guard var item = found, !item.isMissing else { continue }
                item.isMissing = true
                item.missingSince = now
                try item.update(db)
                marked.append(item.id)
            }
            return marked
        }
    }

    /// Writes where the items of a folder now are, from their old relative path to their new one,
    /// without waiting for a scan to find out: Qaama just moved their files. The item keeps its
    /// identifier and everything else; a row left at the new path (a file once there, now missing)
    /// gives way, as only one item can stand at a path.
    public func relocate(inFolder folderID: UUID, paths: [String: String]) async throws {
        guard !paths.isEmpty else { return }
        try await writer.write { db in
            for (old, new) in paths where old != new {
                let found = try CatalogItem
                    .filter(CatalogItem.Col.folderID == folderID && CatalogItem.Col.relativePath == old)
                    .fetchOne(db)
                guard var item = found else { continue }
                try CatalogItem
                    .filter(CatalogItem.Col.folderID == folderID && CatalogItem.Col.relativePath == new && CatalogItem.Col.id != item.id)
                    .deleteAll(db)
                item.relativePath = new
                item.fileName = (new as NSString).lastPathComponent
                try item.update(db, columns: CatalogItem.pathColumns)
            }
        }
    }

    /// Writes that the items under the directory at `old` (a path from the folder's root) are now
    /// under `new`, missing ones included: Qaama just renamed the directory. See `relocate(inFolder:paths:)`.
    public func relocateDirectory(inFolder folderID: UUID, from old: String, to new: String) async throws {
        let prefix = old + "/"
        let escaped = prefix.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        let found = try await writer.read { db in
            try String.fetchAll(db, sql: "SELECT relativePath FROM item WHERE folderID = ? AND relativePath LIKE ? ESCAPE '\\'",
                                arguments: [folderID, escaped + "%"])
        }
        // LIKE ignores the case of ASCII letters: the prefix itself is checked again here.
        let paths = found.filter { $0.hasPrefix(prefix) }.map { ($0, new + "/" + $0.dropFirst(prefix.count)) }
        try await relocate(inFolder: folderID, paths: Dictionary(paths) { first, _ in first })
    }

    /// Deletes items missing for longer than `retention`.
    public func purgeMissing(olderThan retention: TimeInterval = 30 * 24 * 3600, now: Date = .now) async throws -> Int {
        try await writer.write { db in
            try CatalogItem
                .filter(CatalogItem.Col.isMissing == true)
                .filter(Column("missingSince") < now.addingTimeInterval(-retention))
                .deleteAll(db)
        }
    }

    // MARK: - Metadata phase

    /// Items whose header still has to be read; `limit` bounds a batch. Items in `preferring` (those on
    /// screen, typically) come first, then the rest in path order.
    public func itemsNeedingMetadata(inFolder folderID: UUID, limit: Int, preferring preferred: Set<UUID> = []) async throws -> [CatalogItem] {
        try await writer.read { db in
            let pending = CatalogItem
                .filter(CatalogItem.Col.folderID == folderID && CatalogItem.Col.isMissing == false)
                .filter(CatalogItem.Col.metadataRead == nil || CatalogItem.Col.metadataRead < CatalogItem.Col.contentModified)
            var batch: [CatalogItem] = []
            if !preferred.isEmpty {
                batch = try pending.filter(preferred.contains(CatalogItem.Col.id)).limit(limit).fetchAll(db)
            }
            if batch.count < limit {
                let taken = Set(batch.map(\.id))
                let rest = try pending
                    .filter(!taken.contains(CatalogItem.Col.id))
                    .order(CatalogItem.Col.relativePath)
                    .limit(limit - batch.count)
                    .fetchAll(db)
                batch += rest
            }
            return batch
        }
    }

    // MARK: - Search

    /// Items whose file name or keywords hold every word of `text` (see `SearchText`), within one folder
    /// or across all. Empty when `text` has no word.
    public func search(_ text: String, inFolder folderID: UUID? = nil) async throws -> [CatalogItem] {
        var (clauses, arguments) = Self.searchClauses(for: text)
        guard !clauses.isEmpty else { return [] }
        if let folderID {
            clauses.append("item.folderID = ?")
            arguments += [folderID]
        }
        let sql = "SELECT item.* FROM item WHERE " + clauses.joined(separator: " AND ")
        return try await writer.read { [arguments] db in try CatalogItem.fetchAll(db, sql: sql, arguments: arguments) }
    }

    /// One condition per word typed: it must be in the folded file name or in the folded keywords.
    private static func searchClauses(for text: String) -> (clauses: [String], arguments: StatementArguments) {
        var clauses: [String] = []
        var arguments = StatementArguments()
        for word in SearchText.words(in: text) {
            let pattern = SearchText.likePattern(containing: word)
            clauses.append("(item.foldedName LIKE ? ESCAPE '\\' OR item.foldedKeywords LIKE ? ESCAPE '\\')")
            arguments += [pattern, pattern]
        }
        return (clauses, arguments)
    }

    /// Relative paths of every file in the folder, for building the directory tree.
    public func relativePaths(inFolder folderID: UUID) async throws -> [String] {
        try await writer.read { db in
            try String.fetchAll(db, sql: "SELECT relativePath FROM item WHERE folderID = ? AND isMissing = 0", arguments: [folderID])
        }
    }

    // MARK: - Queries

    /// Builds the SQL of a `LibraryQuery` on a folder. Hand-written so the search and the typed filters
    /// share one path.
    static func statement(folderID: UUID, query: LibraryQuery) -> (sql: String, arguments: StatementArguments) {
        var sql = "SELECT item.* FROM item"
        var clauses = ["item.folderID = ?", "item.isMissing = 0"]
        var arguments: StatementArguments = [folderID]

        let search = searchClauses(for: query.searchText)
        clauses += search.clauses
        arguments += search.arguments
        if let folderPath = query.folderPath, !folderPath.isEmpty {
            clauses.append("item.relativePath LIKE ? ESCAPE '\\'")
            let escaped = folderPath.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            arguments += ["\(escaped)/%"]
        }
        if !query.includesPairedJPEGs {
            clauses.append("NOT (item.pairedItemID IS NOT NULL AND item.isRAW = 0)")
        }
        if let keywordScope = query.keywordScope {
            // One folded keyword per line: a keyword is a whole line, between two line breaks.
            let patterns = keywordScope.map { SearchText.likePattern(containing: "\n\(SearchText.fold($0))\n") }
            clauses.append(patterns.isEmpty ? "0" : "(" + patterns.map { _ in "(char(10) || item.foldedKeywords || char(10)) LIKE ? ESCAPE '\\'" }
                .joined(separator: " OR ") + ")")
            arguments += StatementArguments(patterns)
        }
        // The date the user corrected counts before the header's.
        let captureDate = "COALESCE(item.captureDateOverride, item.captureDate)"
        let filters = query.filters
        if filters.favoritesOnly {
            clauses.append("item.isFavorite = 1")
        }
        if let rating = filters.rating {
            clauses.append("item.rating \(rating.comparisonOperator) ?")
            arguments += [rating.stars]
        }
        switch filters.flag {
        case nil: break
        case .picked: clauses.append("item.flag = \(ItemFlag.picked.rawValue)")
        case .rejected: clauses.append("item.flag = \(ItemFlag.rejected.rawValue)")
        case .unflagged: clauses.append("item.flag = \(ItemFlag.none.rawValue)")
        case .notRejected: clauses.append("item.flag <> \(ItemFlag.rejected.rawValue)")
        }
        if let edits = filters.edits {
            clauses.append("item.hasEdit = \(edits == .edited ? 1 : 0)")
        }
        if let fileTypes = filters.fileTypes {
            let own = PhotoFileType.condition(fileTypes, table: "item")
            if query.includesPairedJPEGs {
                clauses.append(own.sql)
                arguments += StatementArguments(own.arguments)
            } else {
                // A pair shows as its RAW, which stands for the JPEG too.
                let twin = PhotoFileType.condition(fileTypes, table: "twin")
                clauses.append("(\(own.sql) OR EXISTS (SELECT 1 FROM item twin WHERE twin.id = item.pairedItemID AND \(twin.sql)))")
                arguments += StatementArguments(own.arguments + twin.arguments)
            }
        }
        if let cameras = filters.cameras {
            clauses.append("item.cameraModel IN (\(databaseQuestionMarks(count: cameras.count)))")
            arguments += StatementArguments(cameras.sorted())
        }
        if let lenses = filters.lenses {
            clauses.append("item.lens IN (\(databaseQuestionMarks(count: lenses.count)))")
            arguments += StatementArguments(lenses.sorted())
        }
        for (column, range) in [("aperture", filters.aperture), ("exposureTime", filters.shutterSpeed), ("iso", filters.iso)] {
            guard let range else { continue }
            clauses.append("item.\(column) IS NOT NULL")
            if range.lowerBound > 0 {
                clauses.append("item.\(column) >= ?")
                arguments += [range.lowerBound]
            }
            if range.upperBound < .infinity {
                clauses.append("item.\(column) <= ?")
                arguments += [range.upperBound]
            }
        }
        if let pixelSize = filters.pixelSize {
            let condition = pixelSize.condition(width: "item.pixelWidth", height: "item.pixelHeight", placeholder: "?")
            clauses.append(condition.format)
            arguments += StatementArguments(condition.arguments)
        }
        if let orientation = filters.orientation {
            clauses.append(orientation.condition(width: "item.pixelWidth", height: "item.pixelHeight"))
        }
        if let mediaKind = filters.mediaKind {
            clauses.append("item.isVideo = \(mediaKind == .videos ? 1 : 0)")
        }
        if let dates = filters.captureDates {
            clauses.append("\(captureDate) >= ? AND \(captureDate) < ?")
            arguments += [dates.lowerBound, dates.upperBound]
        }
        if let place = filters.place {
            // The box around the disc; `refined` then measures the distances.
            let box = place.boxCondition(latitude: Self.effectiveLocation(of: "latitude"), longitude: Self.effectiveLocation(of: "longitude"))
            clauses.append(box.sql)
            arguments += StatementArguments(box.arguments)
        }
        sql += " WHERE " + clauses.joined(separator: " AND ")

        let direction = query.ascending ? "ASC" : "DESC"
        switch query.sort {
        case .captureDate: sql += " ORDER BY \(captureDate) \(direction) NULLS LAST, item.contentModified \(direction)"
        case .modificationDate: sql += " ORDER BY COALESCE(item.sidecarModified, item.contentModified) \(direction)"
        case .rating: sql += " ORDER BY item.rating \(direction), \(captureDate) DESC"
        case .fileName: sql += " ORDER BY item.fileName COLLATE NOCASE \(direction)"
        }
        return (sql, arguments)
    }

    /// The camera models and lens names of a folder's photos, each once: what the Filter panel
    /// offers. A scan of the folder's rows, as the listing itself.
    public func cameraChoices(inFolder folderID: UUID) async throws -> CameraChoices {
        try await writer.read { db in
            let cameras = try String.fetchAll(db, sql: "SELECT DISTINCT cameraModel FROM item WHERE folderID = ? AND isMissing = 0 AND cameraModel <> ''",
                                              arguments: [folderID])
            let lenses = try String.fetchAll(db, sql: "SELECT DISTINCT lens FROM item WHERE folderID = ? AND isMissing = 0 AND lens <> ''",
                                             arguments: [folderID])
            return CameraChoices(cameras: CameraChoices.sorted(cameras), lenses: CameraChoices.sorted(lenses))
        }
    }

    /// One coordinate of where the photo was taken as `CatalogItem.effectiveLocation` tells it: the
    /// user's correction, else the header's, and none for a photo the user said has no location.
    private static func effectiveLocation(of coordinate: String) -> String {
        "CASE WHEN item.locationRemoved THEN NULL ELSE COALESCE(item.\(coordinate)Override, item.\(coordinate)) END"
    }

    /// What the statement of a query can't decide by itself: SQLite only boxes a place filter in,
    /// the distances are measured here.
    private static func refined(_ items: [CatalogItem], for query: LibraryQuery) -> [CatalogItem] {
        guard let place = query.filters.place else { return items }
        return items.filter { item in item.effectiveLocation.map(place.contains) ?? false }
    }

    // MARK: - Observation

    /// Items of a folder sorted and filtered by a query.
    public func items(inFolder folderID: UUID, query: LibraryQuery) async throws -> [CatalogItem] {
        let statement = Self.statement(folderID: folderID, query: query)
        return try await writer.read { db in
            try Self.refined(CatalogItem.fetchAll(db, sql: statement.sql, arguments: statement.arguments), for: query)
        }
    }

    /// Emits the items of a folder matching `query` (current first, then after every change that
    /// alters them) until the consumer stops.
    ///
    /// The listing is read again beside the writer, never on it: the statement of a query always
    /// reads the same columns of `item`, a constant region, so GRDB fetches on a reader of the
    /// pool while the next write goes ahead (one read of 5,000 items takes 60 to 110 ms, which every
    /// write used to wait for). Writes made during a read are gathered into one more read, and a
    /// consumer busy with a listing only gets the latest one, not each in between. An in-memory
    /// catalog (a queue) delivers the same values, reading on its writer.
    public func observeItems(inFolder folderID: UUID, query: LibraryQuery = .default) -> AsyncThrowingStream<[CatalogItem], Error> {
        observeItems(inFolder: folderID, query: query, beforeEachFetch: nil)
    }

    /// The same, calling `beforeEachFetch` on the queue that fetches, before each fetch: for tests
    /// that hold a fetch back.
    func observeItems(inFolder folderID: UUID, query: LibraryQuery,
                      beforeEachFetch: (@Sendable () -> Void)?) -> AsyncThrowingStream<[CatalogItem], Error>
    {
        let statement = Self.statement(folderID: folderID, query: query)
        let observation = ValueObservation.trackingConstantRegion { db in
            beforeEachFetch?()
            return try Self.refined(CatalogItem.fetchAll(db, sql: statement.sql, arguments: statement.arguments), for: query)
        }
        // Any write to `item` reads the listing again, one in another folder or one that changed
        // nothing too: what comes out the same isn't delivered.
        .removeDuplicates()
        let writer = writer
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    for try await items in observation.values(in: writer, bufferingPolicy: .bufferingNewest(1)) {
                        continuation.yield(items)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Why the catalog couldn't be opened.
public nonisolated enum CatalogStoreError: Error, LocalizedError, Sendable {
    /// The file was migrated by a newer build of Qaama than this one.
    case newerSchema

    public var errorDescription: String? {
        switch self {
        case .newerSchema:
            "The catalog was updated by a newer version of Qaama. This version leaves it as it is and works without it until you open the newer one again: folders are listed again from their files, and nothing in them is lost."
        }
    }
}
