import BenchKit
import CoreFoundation
import Foundation

/// How long the main thread stays busy between two sleeps of its run loop: what a dropped frame
/// is made of. Each turn runs from the loop waking up to it going back to sleep, so the event (or
/// the change a scenario makes), SwiftUI's update and its layout all count in the same turn.
///
/// Scenarios run in a `Task` on the main actor and `await` between their steps: a run loop spun
/// from inside a main-actor job wouldn't run the other main-actor jobs (measured: it doesn't), and
/// the app's own `Task`s and `.task`s would never run.
final class TurnMonitor {
    static let shared = TurnMonitor()

    /// One turn longer than this is a dropped frame at 120 Hz.
    static let longTurn = 8.0

    private(set) var turns: [Double] = []
    /// When the last turn that did real work (over a millisecond) ended, in nanoseconds of uptime.
    private(set) var lastWorkEnd: UInt64 = 0
    private var turnStart: UInt64?
    private var observers: [CFRunLoopObserver] = []

    private init() {}

    func install() {
        guard observers.isEmpty else { return }
        // First of everything when the loop wakes up, last of everything before it sleeps.
        let wake = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { [unowned self] _, _ in
            if turnStart == nil {
                turnStart = Self.now
            }
        }
        let sleep = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [unowned self] _, _ in
            endTurn()
        }
        for observer in [wake, sleep].compactMap(\.self) {
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            observers.append(observer)
        }
    }

    private func endTurn() {
        let end = Self.now
        guard let start = turnStart else { return }
        turnStart = nil
        let milliseconds = Double(end - start) / 1e6
        turns.append(milliseconds)
        if milliseconds > 1 {
            lastWorkEnd = end
        }
    }

    static var now: UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    /// Runs `change`, waits until the main thread has stayed idle for `quiet`, and tells the turns
    /// it took. The turn `change` runs in counts from its start.
    func measure(quiet: Duration = .milliseconds(60), timeout: Duration = .seconds(5), _ change: () -> Void) async -> Turns {
        turns = []
        turnStart = Self.now
        lastWorkEnd = Self.now
        change()
        await settle(quiet: quiet, timeout: timeout)
        return Turns(durations: turns)
    }

    /// Runs `change` once per frame, `interval` apart, as a drag or a scroll gives its events, then
    /// waits for the main thread to be idle; tells every turn of the whole run.
    func measureFrames(_ frames: Int, interval: Duration, quiet: Duration = .milliseconds(60), _ change: (Int) -> Void) async -> Turns {
        turns = []
        turnStart = Self.now
        lastWorkEnd = Self.now
        for frame in 0 ..< frames {
            change(frame)
            try? await Task.sleep(for: interval)
        }
        await settle(quiet: quiet)
        return Turns(durations: turns)
    }

    /// Waits until no turn did real work for `quiet`, or `timeout` went by.
    func settle(quiet: Duration = .milliseconds(60), timeout: Duration = .seconds(5)) async {
        let quietNanoseconds = UInt64(Bench.milliseconds(quiet) * 1e6)
        let deadline = Self.now + UInt64(Bench.milliseconds(timeout) * 1e6)
        repeat {
            try? await Task.sleep(for: .milliseconds(4))
        } while Self.now < deadline && (turnStart.map { Self.now - $0 > 1_000_000 } ?? false || Self.now - lastWorkEnd < quietNanoseconds)
    }
}

/// The turns of the main run loop one change took.
struct Turns {
    var durations: [Double]

    /// The longest: what the user sees as one hitch.
    var worst: Double {
        durations.max() ?? 0
    }

    /// The time spent in turns longer than a frame at 120 Hz: how long the interface was stuck.
    var long: Double {
        durations.filter { $0 > TurnMonitor.longTurn }.reduce(0, +)
    }

    var busy: Double {
        durations.reduce(0, +)
    }
}

/// Turns measured over several runs of the same change, as results for the report: the worst turn
/// of each run (against `budget`), and the time spent in long turns.
struct TurnSeries {
    let name: String
    var budget: Double?
    var detail: String
    private(set) var runs: [Turns] = []

    init(_ name: String, budget: Double? = 16, detail: String) {
        self.name = name
        self.budget = budget
        self.detail = detail
    }

    mutating func append(_ turns: Turns) {
        runs.append(turns)
    }

    var results: [BenchResult] {
        let busy = runs.map(\.busy).sorted()
        let median = busy.isEmpty ? 0 : busy[busy.count / 2]
        return [
            BenchResult(name: "\(name).worst", samples: runs.map(\.worst), budget: budget,
                        detail: "\(detail); worst main-thread turn per run, \(runs.count) runs; median busy \(String(format: "%.1f", median)) ms"),
            BenchResult(name: "\(name).long", samples: runs.map(\.long),
                        detail: "\(detail); time in turns over \(Int(TurnMonitor.longTurn)) ms per run"),
        ]
    }
}
