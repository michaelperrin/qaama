import BenchKit
import Foundation

/// Timing helpers on top of `Bench`: the asynchronous variant isolated to the main actor (the
/// editor and the sources are main-actor objects), and results of durations measured by hand.
enum Measure {
    /// As `Bench.measure`, for asynchronous work driven from the main actor.
    static func run(_ name: String, iterations: Int, warmup: Int = 2, budget: Double? = nil, detail: String,
                    _ body: (Int) async throws -> Void) async rethrows -> BenchResult
    {
        for index in 0 ..< warmup {
            try await body(-1 - index)
        }
        let before = Bench.footprint()
        var samples: [Double] = []
        let clock = ContinuousClock()
        for index in 0 ..< iterations {
            let start = clock.now
            try await body(index)
            samples.append(Bench.milliseconds(clock.now - start))
        }
        return BenchResult(name: name, samples: samples, budget: budget, footprintGrowth: megabytes(Bench.footprint() - before), detail: detail)
    }

    /// A result from durations the scenario measured itself.
    static func result(_ name: String, _ durations: [Duration], budget: Double? = nil, footprintGrowth: Int64? = nil, detail: String) -> BenchResult {
        BenchResult(name: name, samples: durations.map(Bench.milliseconds), budget: budget, footprintGrowth: footprintGrowth.map(megabytes), detail: detail)
    }

    /// Times one call.
    static func time<T>(_ body: () async throws -> T) async rethrows -> (T, Duration) {
        let clock = ContinuousClock()
        let start = clock.now
        let value = try await body()
        return (value, clock.now - start)
    }

    /// The slider position of a run of `Bench.measure` with `warmup` runs first: the warmup runs
    /// take positions 0 and 1, the measured ones the next, so no two runs render the same setting.
    static func position(_ index: Int, warmup: Int = 2) -> Int {
        index < 0 ? -1 - index : index + warmup
    }

    /// A value between `from` and `to` for each of `count` positions.
    static func value(_ position: Int, of count: Int, from: Double, to: Double) -> Double {
        from + (to - from) * Double(position) / Double(max(count - 1, 1))
    }

    static func megabytes(_ bytes: Int64) -> Double {
        Double(bytes) / 1_048_576
    }

    /// Waits until `condition` holds, polling every millisecond, for `timeout` at most. Returns
    /// whether it held.
    @discardableResult
    static func until(timeout: Duration = .seconds(30), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline {
                return false
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return true
    }
}

/// A failure of the benchmark's own set-up, as opposed to something measured.
struct BenchSetupError: Error, LocalizedError {
    var message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}
