import Foundation
import GRDB
import Observation
import OSLog

/// The keywords given to the photos of every library: the rows of Keywords in the sidebar, kept
/// current while it is shown.
///
/// Read from the catalog alone, as `CaptureYearList` is: the folders' items and the index of the
/// Photos library both hold every photo's keywords. Until the Photos index has read the whole
/// library, the list is missing what it hasn't.
@Observable
public final class KeywordList {
    /// Each keyword once, in no particular order.
    public private(set) var keywords: Set<String> = []
    /// True once the catalog has been read.
    public private(set) var isLoaded = false

    /// Whether the keywords of the Photos library are listed: not when the app does without it.
    public var includesPhotos = true {
        didSet {
            if includesPhotos != oldValue, watching != nil {
                watching?.cancel()
                watching = nil
                start()
            }
        }
    }

    private let store: CatalogStore
    @ObservationIgnored private var watching: Task<Void, Never>?
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "KeywordList")

    public init(store: CatalogStore) {
        self.store = store
    }

    isolated deinit {
        watching?.cancel()
    }

    /// Reads the catalog and follows its changes, until the list goes. Again when called again:
    /// once is enough.
    public func start() {
        guard watching == nil else { return }
        let stream = store.observeKeywords(includingPhotos: includesPhotos)
        watching = Task { [weak self, logger] in
            do {
                for try await keywords in stream {
                    guard let self else { return }
                    if keywords != self.keywords {
                        self.keywords = keywords
                    }
                    isLoaded = true
                }
            } catch is CancellationError {
            } catch {
                logger.error("Couldn't read the keywords: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

nonisolated extension CatalogStore {
    /// Emits the keywords of every library now, then after every change of the folders' items or
    /// of the Photos index that alters them, until the consumer stops. Read beside the writer, as
    /// the capture months are (see `observeCaptureYears`).
    func observeKeywords(includingPhotos: Bool) -> AsyncThrowingStream<Set<String>, Error> {
        let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "KeywordList")
        let observation = ValueObservation.trackingConstantRegion { db in
            let clock = ContinuousClock()
            let start = clock.now
            let keywords = try Self.keywordsInUse(db, includingPhotos: includingPhotos)
            logger.debug("Read \(keywords.count) keywords in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return keywords
        }
        .removeDuplicates()
        let writer = writer
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    for try await keywords in observation.values(in: writer, bufferingPolicy: .bufferingNewest(1)) {
                        continuation.yield(keywords)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The keywords of the folders' photos that are there, and of the Photos library.
    static func keywordsInUse(_ db: Database, includingPhotos: Bool = true) throws -> Set<String> {
        var keywords: Set<String> = []
        let decoder = JSONDecoder()
        let lists = try String.fetchCursor(db, sql: "SELECT DISTINCT keywords FROM item WHERE keywords != '[]' AND isMissing = 0")
        while let json = try lists.next() {
            keywords.formUnion((try? decoder.decode([String].self, from: Data(json.utf8))) ?? [])
        }
        guard includingPhotos else { return keywords }
        try keywords.formUnion(String.fetchAll(db, sql: "SELECT DISTINCT keyword FROM photosAssetKeyword"))
        return keywords
    }
}
