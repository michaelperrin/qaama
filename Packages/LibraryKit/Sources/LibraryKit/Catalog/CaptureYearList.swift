import Foundation
import GRDB
import Observation
import OSLog

/// The years and months in which the photos of every library were taken: the rows of Dates in the
/// sidebar, kept current while it is shown.
///
/// Read from the catalog alone, never from PhotoKit: the folders' items and the index of the Photos
/// library both hold every photo's capture date (reading them from PhotoKit took 1.3 s for 74,000
/// photos). The photos the listings leave out are left out here too: JPEG twins of a folder's RAW
/// files, files gone missing, and photos of the Photos library deleted in Qaama (`PhotosTrash`). The
/// JPEG twins of the Photos library are counted: they share their RAW's date, so its month. Until
/// the Photos index has read the whole library, the list is missing what it hasn't.
@Observable
public final class CaptureYearList {
    public private(set) var years: [CaptureYear] = []
    /// True once the catalog has been read.
    public private(set) var isLoaded = false

    /// Whether the photos of the Photos library count: not when the app does without it.
    public var includesPhotos = true {
        didSet {
            if includesPhotos != oldValue, watching != nil {
                watchAgain()
            }
        }
    }

    private let store: CatalogStore
    private let trash: PhotosTrash
    private let calendar: Calendar
    @ObservationIgnored private var watching: Task<Void, Never>?
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "CaptureYearList")

    public init(store: CatalogStore, trash: PhotosTrash, calendar: Calendar = CapturePeriod.calendar) {
        self.store = store
        self.trash = trash
        self.calendar = calendar
    }

    isolated deinit {
        watching?.cancel()
    }

    /// Reads the catalog and follows its changes, until the list goes. Again when called again:
    /// once is enough.
    public func start() {
        guard watching == nil else { return }
        watch()
    }

    /// Follows the catalog with the deleted photos of now, and starts again when they change.
    private func watch() {
        let trashed = withObservationTracking {
            trash.ids
        } onChange: { [weak self] in
            Task { @MainActor in self?.watchAgain() }
        }
        let stream = store.observeCaptureYears(leavingOutPhotos: trashed, includingPhotos: includesPhotos, calendar: calendar)
        watching = Task { [weak self, logger] in
            do {
                for try await years in stream {
                    guard let self else { return }
                    if years != self.years {
                        self.years = years
                    }
                    isLoaded = true
                }
            } catch is CancellationError {
            } catch {
                logger.error("Couldn't read the capture dates: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func watchAgain() {
        watching?.cancel()
        watch()
    }
}

nonisolated extension CatalogStore {
    /// Emits the years and months of `captureYears` now, then after every change of the folders'
    /// items or of the Photos index that alters them, until the consumer stops.
    ///
    /// Read beside the writer: the statements read the same columns every time (`trashed` and
    /// `includingPhotos` are fixed for the observation), a constant region, so the indexers' writes don't wait for it.
    func observeCaptureYears(leavingOutPhotos trashed: Set<String>, includingPhotos: Bool, calendar: Calendar) -> AsyncThrowingStream<[CaptureYear], Error> {
        let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "CaptureYearList")
        let observation = ValueObservation.trackingConstantRegion { db in
            let clock = ContinuousClock()
            let start = clock.now
            let years = try Self.captureYears(db, leavingOutPhotos: trashed, includingPhotos: includingPhotos, calendar: calendar)
            logger.debug("Read the capture months in \((clock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return years
        }
        .removeDuplicates()
        let writer = writer
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    for try await years in observation.values(in: writer, bufferingPolicy: .bufferingNewest(1)) {
                        continuation.yield(years)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The years and months holding photos of a folder or of the Photos library, as the listings
    /// date them: a folder's photo by the date the user corrected, else its header's.
    static func captureYears(_ db: Database, leavingOutPhotos trashed: Set<String>, includingPhotos: Bool = true, calendar: Calendar) throws -> [CaptureYear] {
        var tally = CaptureMonthTally(calendar: calendar)
        let captureDate = "COALESCE(captureDateOverride, captureDate)"
        let dates = try Date.fetchCursor(db, sql: """
        SELECT \(captureDate) FROM item
        WHERE isMissing = 0 AND NOT (pairedItemID IS NOT NULL AND isRAW = 0) AND \(captureDate) IS NOT NULL
        ORDER BY \(captureDate)
        """)
        while let date = try dates.next() {
            tally.add(date)
        }
        guard includingPhotos else { return tally.years }
        let seconds = try Int64.fetchCursor(db, sql: "SELECT captureSecond FROM photosAsset WHERE captureSecond IS NOT NULL ORDER BY captureSecond")
        while let second = try seconds.next() {
            tally.add(Date(timeIntervalSince1970: TimeInterval(second)))
        }
        // Few, and only for the observation that has some: its region stays the same throughout.
        let trashed = Array(trashed)
        for start in stride(from: 0, to: trashed.count, by: 500) {
            let slice = Array(trashed[start ..< min(start + 500, trashed.count)])
            let marks = databaseQuestionMarks(count: slice.count)
            let deleted = try Int64.fetchAll(db, sql: "SELECT captureSecond FROM photosAsset WHERE id IN (\(marks)) AND captureSecond IS NOT NULL",
                                             arguments: StatementArguments(slice))
            for second in deleted {
                tally.add(Date(timeIntervalSince1970: TimeInterval(second)), count: -1)
            }
        }
        return tally.years
    }
}
