import BenchKit
import Foundation
import ImageIOKit
import LibraryKit

/// Scenario 5: a folder of N tiny JPEGs with EXIF dates, in an on-disk catalog as the app keeps
/// it. The first scan to "listed" (`FolderIndexer`: lister + reconciliation), the metadata phase to
/// the end (`MetadataIndexer`), a rescan with nothing changed, the catalog query each observation
/// runs, then through a `FolderLibrarySource`: one rating and the time until the listing shows
/// it, and 500 ratings at once. Plus the timeline of a large listing and EXIF date parsing.
enum LibraryScenarios {
    static let sizes = [1000, 5000]

    static var all: [Scenario] {
        sizes.map { count in Scenario("library/\(count)") { try await folder(count: count) } } + [
            Scenario("library/timeline") { timeline() },
            Scenario("library/exif-dates") { exifDates() },
        ]
    }

    static func folder(count: Int) async throws -> [BenchResult] {
        let base = try Fixtures.temporaryFolder("library-\(count)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "Photos")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Fixtures.library(count: count, in: root)
        let size = "\(count) JPEGs of 64x48 with EXIF dates, \(count / 500) subfolders, on-disk catalog"
        var results: [BenchResult] = []

        // Three first scans, each into a new catalog.
        var listing: [Duration] = []
        var metadata: [Duration] = []
        var batchQueries: [Duration] = []
        var store = try CatalogStore(url: base.appending(path: "catalog-0.sqlite"))
        var folder = CatalogFolder(bookmark: Data(), displayName: "Photos")
        for run in 0 ..< 3 {
            store = try CatalogStore(url: base.appending(path: "catalog-\(run).sqlite"))
            folder = CatalogFolder(bookmark: Data(), displayName: "Photos")
            let (indexed, listed) = try await Measure.time { try await FolderIndexer(store: store).index(folder: folder, at: root) }
            guard indexed.listed == count else { throw BenchSetupError("Listed \(indexed.listed) of \(count)") }
            listing.append(listed)
            // One batch query of the metadata phase, with everything still to read.
            for _ in 0 ..< 3 {
                let (_, queried) = try await Measure.time { try await store.itemsNeedingMetadata(inFolder: folder.id, limit: MetadataIndexer.defaultBatchSize) }
                batchQueries.append(queried)
            }
            let (read, duration) = try await Measure.time { try await MetadataIndexer(store: store).run(folder: folder, at: root) }
            guard read == count else { throw BenchSetupError("Read \(read) of \(count) headers") }
            metadata.append(duration)
        }
        results.append(Measure.result("library/first-scan-listed-\(count)", listing, detail: "FolderIndexer.index into an empty catalog; \(size)"))
        results.append(Measure.result("library/metadata-batch-query-\(count)", batchQueries,
                                      detail: "CatalogStore.itemsNeedingMetadata, one batch of \(MetadataIndexer.defaultBatchSize), all \(count) pending; the phase runs \(count / MetadataIndexer.defaultBatchSize) of them"))
        results.append(Measure.result("library/metadata-phase-\(count)", metadata, detail: "MetadataIndexer.run to the end; \(size)"))

        // The same two phases as the app runs them: the source observes the catalog all along,
        // and every batch of headers saved has the observation read the folder again.
        var observedListing: [Duration] = []
        var observedMetadata: [Duration] = []
        for run in 0 ..< (count > 1000 ? 1 : 2) {
            let observedStore = try CatalogStore(url: base.appending(path: "catalog-observed-\(run).sqlite"))
            let observedFolder = CatalogFolder(bookmark: Data(), displayName: "Photos")
            try await observedStore.save(observedFolder)
            var deliveries = 0
            let stream = observedStore.observeItems(inFolder: observedFolder.id)
            let observer = Task { @MainActor in
                for try await _ in stream {
                    deliveries += 1
                }
            }
            defer { observer.cancel() }
            await Measure.until { deliveries > 0 }
            let (_, listed) = try await Measure.time { try await FolderIndexer(store: observedStore).index(folder: observedFolder, at: root) }
            observedListing.append(listed)
            let (_, read) = try await Measure.time { try await MetadataIndexer(store: observedStore).run(folder: observedFolder, at: root) }
            observedMetadata.append(read)
            observer.cancel()
        }
        results.append(Measure.result("library/first-scan-listed-observed-\(count)", observedListing, detail: "FolderIndexer.index with the catalog observed, as in the app; \(size)"))
        results.append(Measure.result("library/metadata-phase-observed-\(count)", observedMetadata,
                                      detail: "MetadataIndexer.run with the catalog observed, as in the app: \(count / MetadataIndexer.defaultBatchSize) batches, each re-read by the observation"))

        var none: [Duration] = []
        for _ in 0 ..< 3 {
            let (batch, queried) = try await Measure.time { try await store.itemsNeedingMetadata(inFolder: folder.id, limit: MetadataIndexer.defaultBatchSize) }
            guard batch.isEmpty else { throw BenchSetupError("Headers left to read") }
            none.append(queried)
        }
        results.append(Measure.result("library/metadata-last-query-\(count)", none,
                                      detail: "CatalogStore.itemsNeedingMetadata once every header is read: the query that ends the phase, the slowest one"))

        var lists: [Duration] = []
        for _ in 0 ..< 3 {
            let (_, duration) = try await Measure.time { try await Task.detached { try FolderLister.list(root) }.value }
            lists.append(duration)
        }
        results.append(Measure.result("library/list-files-\(count)", lists, detail: "FolderLister.list alone: the file system's part of a scan"))

        var rescans: [Duration] = []
        for _ in 0 ..< 3 {
            let (_, duration) = try await Measure.time { try await FolderIndexer(store: store).index(folder: folder, at: root) }
            rescans.append(duration)
        }
        results.append(Measure.result("library/rescan-unchanged-\(count)", rescans, detail: "FolderIndexer.index again, nothing changed on disk; \(size)"))

        var fetches: [Duration] = []
        for _ in 0 ..< 5 {
            let (items, duration) = try await Measure.time { try await store.items(inFolder: folder.id, query: .default) }
            guard items.count == count else { throw BenchSetupError("Fetched \(items.count) of \(count)") }
            fetches.append(duration)
        }
        results.append(Measure.result("library/catalog-fetch-\(count)", fetches, detail: "CatalogStore.items for the default query: what the observation reads again after every write"))

        // One decision written straight into the catalog, nothing observing it.
        let items = try await store.items(inFolder: folder.id)
        var bare: [Duration] = []
        for run in 0 ..< 10 {
            var item = items[run * (count / 10)]
            item.rating = run % 5 + 1
            let (_, duration) = try await Measure.time { try await store.saveDecisions(of: item) }
            bare.append(duration)
        }
        results.append(Measure.result("library/catalog-decision-unobserved-\(count)", bare, detail: "CatalogStore.saveDecisions of one item, no observation running"))

        // Through the source, as the grid uses it. Its own load rescans (nothing changed).
        let source = FolderLibrarySource(folder: folder, url: root, store: store, previewCache: PreviewCache(directory: base.appending(path: "Previews")),
                                         trash: .system)
        await source.load()
        await Measure.until { source.assets.count == count && !source.isScanning }
        guard source.assets.count == count else { throw BenchSetupError("The source lists \(source.assets.count) of \(count)") }

        var writes: [Duration] = []
        var shown: [Duration] = []
        for run in 0 ..< 10 {
            let id = source.assets[run * (count / 10)].id
            let rating = (source.asset(id: id)?.rating ?? 0) % 5 + 1
            let clock = ContinuousClock()
            let start = clock.now
            guard let asset = source.asset(id: id) else { throw BenchSetupError("No asset") }
            let failures = await source.write([AssetChangeRequest(asset: asset, change: .rating(rating))])
            guard failures.isEmpty else { throw BenchSetupError("Rating not written") }
            writes.append(clock.now - start)
            let listed = await Measure.until(timeout: .seconds(10)) { source.index(of: id).map { source.assets[$0].rating == rating } == true }
            guard listed else { throw BenchSetupError("The listing never showed the rating") }
            shown.append(clock.now - start)
            // The sidecar write wakes the folder watcher, whose rescan is part of the app's life
            // but not of the next measurement.
            try? await Task.sleep(for: .milliseconds(300))
            await Measure.until { !source.isScanning }
        }
        var observed: [Duration] = []
        for run in 0 ..< 10 {
            var item = items[run * (count / 10) + 1]
            item.rating = run % 5 + 1
            let (_, duration) = try await Measure.time { try await store.saveDecisions(of: item) }
            observed.append(duration)
            try? await Task.sleep(for: .milliseconds(200))
        }
        results.append(Measure.result("library/catalog-decision-observed-\(count)", observed,
                                      detail: "CatalogStore.saveDecisions of one item while the source observes the folder"))
        results.append(Measure.result("library/rating-write-\(count)", writes, budget: 16, detail: "FolderLibrarySource.write of one rating until it returns (sidecar + catalog)"))
        results.append(Measure.result("library/rating-shown-\(count)", shown, budget: 100,
                                      detail: "the same until source.assets shows it: the catalog observation re-reads the whole folder"))

        var batches: [Duration] = []
        var batchesShown: [Duration] = []
        for run in 0 ..< 3 {
            let rating = run + 2
            let picked = (0 ..< 500).map { source.assets[$0 * (count / 500)] }
            let clock = ContinuousClock()
            let start = clock.now
            let failures = await source.write(picked.map { AssetChangeRequest(asset: $0, change: .rating(rating)) })
            guard failures.isEmpty else { throw BenchSetupError("\(failures.count) ratings not written") }
            batches.append(clock.now - start)
            let ids = picked.map(\.id)
            await Measure.until(timeout: .seconds(30)) { ids.allSatisfy { id in source.index(of: id).map { source.assets[$0].rating == rating } == true } }
            batchesShown.append(clock.now - start)
            try? await Task.sleep(for: .milliseconds(300))
            await Measure.until { !source.isScanning }
        }
        results.append(Measure.result("library/ratings-500-write-\(count)", batches, detail: "FolderLibrarySource.write of 500 ratings at once until it returns"))
        results.append(Measure.result("library/ratings-500-shown-\(count)", batchesShown, detail: "the same until the listing shows all of them"))
        return results
    }

    /// The timeline a source builds at every delivery of its listing, for the size the plan
    /// measured the grid with (74,000 photos), and the cell identifiers the grid scrolls by.
    static func timeline() -> [BenchResult] {
        let count = 74000
        let newest = Date(timeIntervalSince1970: 1_795_000_000)
        // About 25 photos a day over eight years, newest first, a few without a date at the end.
        let dates: [Date?] = (0 ..< count).map { $0 >= count - 200 ? nil : newest.addingTimeInterval(-Double($0) * 3400) }
        var built: DateTimeline?
        let build = Bench.measure("library/timeline-74k", iterations: 10, detail: "DateTimeline(dates:) for 74,000 dates over about eight years") { _ in
            built = DateTimeline(dates: dates)
        }
        guard let timeline = built else { return [build] }
        let rows = Bench.measure("library/row-ids-74k", iterations: 10, detail: "DateTimeline.rowID for each of 74,000 rows (\(timeline.sections.count) sections)") { _ in
            var found = 0
            for row in 0 ..< count where timeline.rowID(row) != nil {
                found += 1
            }
            precondition(found == count)
        }
        let sections = Bench.measure("library/section-rows-74k", iterations: 10, detail: "GridSectionRows of every section, every identifier visited") { _ in
            var visited = 0
            for section in timeline.sections {
                for id in GridSectionRows(section) where id.row >= 0 {
                    visited += 1
                }
            }
            precondition(visited == count)
        }
        return [build, rows, sections]
    }

    /// `ExifDate.date(from:offset:)` (a `Date.ParseStrategy` since the audit), compared with a
    /// `DateFormatter` kept per time zone, the other way to stop making one per call.
    static func exifDates() -> [BenchResult] {
        let strings: [String] = (0 ..< 10000).map { (index: Int) -> String in
            let parts: [CVarArg] = [10 + index % 16, 1 + index % 12, 1 + index % 28, index % 24, index % 60, (index * 7) % 60]
            return String(format: "20%02d:%02d:%02d %02d:%02d:%02d", arguments: parts)
        }
        let offsets: [String?] = (0 ..< 10000).map { $0 % 2 == 0 ? "+01:00" : nil }
        let parsed = Bench.measure("library/exif-date-10k", iterations: 5, warmup: 1, detail: "ExifDate.date(from:offset:) on 10,000 strings, half with an offset") { _ in
            var count = 0
            for index in strings.indices where ExifDate.date(from: strings[index], offset: offsets[index]) != nil {
                count += 1
            }
            precondition(count == strings.count)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let paris = TimeZone(secondsFromGMT: 3600)!
        let other = formatter.copy() as! DateFormatter
        formatter.timeZone = paris
        other.timeZone = .current
        let reused = Bench.measure("library/exif-date-10k-kept-formatters", iterations: 5, warmup: 1,
                                   detail: "the same with a DateFormatter kept per time zone (reference)")
        { _ in
            var count = 0
            for index in strings.indices where (offsets[index] == nil ? other : formatter).date(from: strings[index]) != nil {
                count += 1
            }
            precondition(count == strings.count)
        }
        return [parsed, reused]
    }
}
