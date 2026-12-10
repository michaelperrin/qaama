import CoreFoundation
import OSLog

/// Counts the cells the grids are asked for in one turn of the main thread, and tells the log when
/// that is far more than a screen holds.
///
/// A lazy grid makes the cells it shows and a few around. It also makes every cell on its way when
/// it walks to a row rather than jumping to it, which SwiftUI does when the place it estimated for
/// the row is off, or when it looks for a row its section no longer holds (docs/PLAN.md). With tens
/// of thousands of photos that holds the main thread for seconds, and the app was killed twice in a
/// layout that made them all (2026-12-02, 2026-12-10). A turn that never ends tells nothing
/// afterwards, so a walk is told while it goes, each time its count doubles.
///
/// One for the app: a meter, which only counts. Nothing here changes what a grid shows.
@MainActor
final class GridBuildMeter {
    static let shared = GridBuildMeter()

    /// Cells made, the rows they span and the time their rows took to read from the source.
    nonisolated struct Count {
        var cells = 0
        var lowest = Int.max
        var highest = Int.min
        var reading = Duration.zero

        fileprivate mutating func add(row: Int, reading: Duration) {
            cells += 1
            lowest = min(lowest, row)
            highest = max(highest, row)
            self.reading += reading
        }

        /// "344 cells, rows 0 to 73950, read in 12 ms".
        var description: String {
            guard cells > 0 else { return "no cell" }
            return "\(cells) cells, rows \(lowest) to \(highest), read in \(GridBuildMeter.milliseconds(reading)) ms"
        }
    }

    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "GridBuildMeter")
    /// A turn that made more cells than this gets a line: several screens of them, where a change
    /// of the library only has the cells on screen made again.
    private static let notable = 600
    /// A layout still going at this many cells is a walk: told at once, then each time it doubles.
    private static let walk = 3000

    private var turn = Count()
    /// The rows last read, in order: how a walk goes (one way, or back and forth between two places).
    private var lastRows: [Int] = []
    private static let rowsKept = 24
    private var turnBegan: ContinuousClock.Instant?
    private var nextAlarm = GridBuildMeter.walk
    /// What was made since `follow()` was last called.
    private(set) var followed = Count()
    /// Where a grid was last sent by the app itself, and when: told with a walk, which it may explain.
    private var lastScroll: (description: String, at: ContinuousClock.Instant)?

    private init() {}

    /// Reads a row of the listing for the cell being made, and counts it.
    func read<Row>(_ row: Int, _ read: () -> Row) -> Row {
        let start = ContinuousClock.now
        let value = read()
        let end = ContinuousClock.now
        if turnBegan == nil {
            turnBegan = start
            MainThreadTurn.afterThisTurn { [weak self] in self?.endTurn() }
        }
        turn.add(row: row, reading: end - start)
        followed.add(row: row, reading: end - start)
        if lastRows.count == Self.rowsKept {
            lastRows.removeFirst()
        }
        lastRows.append(row)
        if turn.cells >= nextAlarm {
            nextAlarm *= 2
            Self.logger.error("""
            A grid is walking: \(self.turn.description, privacy: .public) so far in one turn of \
            \(Self.milliseconds(end - (self.turnBegan ?? end)), privacy: .public) ms, the last ones rows \
            \(self.lastRows.map(String.init).joined(separator: " "), privacy: .public); \(self.scrollDescription(at: end), privacy: .public)
            """)
        }
        return value
    }

    /// Notes where a grid is sent by the app itself (a place it comes back to, the end of a listing).
    func noteScroll(_ description: String) {
        lastScroll = (description, .now)
    }

    /// Starts counting what `followed` tells: for a caller that follows one change of its own.
    func follow() {
        followed = Count()
    }

    private func endTurn() {
        let now = ContinuousClock.now
        if turn.cells >= Self.notable, let turnBegan {
            Self.logger.notice("""
            A grid made \(self.turn.description, privacy: .public) in one turn of \
            \(Self.milliseconds(now - turnBegan), privacy: .public) ms; \(self.scrollDescription(at: now), privacy: .public)
            """)
        }
        turn = Count()
        turnBegan = nil
        nextAlarm = Self.walk
    }

    private func scrollDescription(at now: ContinuousClock.Instant) -> String {
        guard let lastScroll else { return "never sent anywhere" }
        return "last sent to \(lastScroll.description) \(Self.milliseconds(now - lastScroll.at)) ms earlier"
    }

    fileprivate nonisolated static func milliseconds(_ duration: Duration) -> Int {
        Int((duration / .milliseconds(1)).rounded())
    }
}

/// The end of the turn the main thread is in: once SwiftUI has updated and laid out what the code
/// running now changed, and the window has drawn. A `Task` started now may run before that layout.
@MainActor
enum MainThreadTurn {
    /// Runs `block` once, when the main run loop next goes back to sleep.
    static func afterThisTurn(_ block: @escaping @MainActor () -> Void) {
        // After everything else that waits for the end of the turn, Core Animation's commit included.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            MainActor.assumeIsolated { block() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
