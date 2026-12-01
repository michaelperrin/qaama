import Foundation

/// The durations of one thing measured several times, and what it is allowed to cost.
public nonisolated struct BenchResult: Codable, Hashable, Sendable {
    /// Unique within a benchmark executable, "group/what", e.g. "render/exposure-24mp".
    public var name: String
    /// Milliseconds, sorted.
    public var samples: [Double]
    /// What one sample may cost at most, in milliseconds (16 for anything run per slider move).
    public var budget: Double?
    /// Growth of the process's memory footprint over the samples, in megabytes.
    public var footprintGrowth: Double?
    /// What was measured, and on how much data.
    public var detail: String

    public init(name: String, samples: [Double], budget: Double? = nil, footprintGrowth: Double? = nil, detail: String = "") {
        self.name = name
        self.samples = samples.sorted()
        self.budget = budget
        self.footprintGrowth = footprintGrowth
        self.detail = detail
    }

    public var median: Double {
        percentile(0.5)
    }

    public var p95: Double {
        percentile(0.95)
    }

    public var max: Double {
        samples.last ?? 0
    }

    /// Whether the slowest sample but one in twenty stays within the budget.
    public var isOverBudget: Bool {
        budget.map { p95 > $0 } ?? false
    }

    /// Nearest-rank percentile of the sorted samples.
    public func percentile(_ fraction: Double) -> Double {
        guard !samples.isEmpty else { return 0 }
        let rank = Int((fraction * Double(samples.count)).rounded(.up)) - 1
        return samples[Swift.max(0, Swift.min(samples.count - 1, rank))]
    }
}

/// Everything one run of a benchmark executable measured.
public nonisolated struct BenchReport: Codable, Sendable {
    /// "debug" or "release": the app is developed in Debug, several times slower.
    public var configuration: String
    /// Hardware model and system version, for comparing like with like.
    public var machine: String
    public var results: [BenchResult]

    public init(configuration: String, machine: String, results: [BenchResult]) {
        self.configuration = configuration
        self.machine = machine
        self.results = results
    }
}
