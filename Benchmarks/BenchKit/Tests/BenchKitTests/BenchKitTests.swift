@testable import BenchKit
import Testing

struct BenchKitTests {
    @Test func percentilesAreTakenOnTheSortedSamples() {
        let measurement = BenchResult(name: "a", samples: [5, 1, 4, 2, 3, 10, 6, 7, 8, 9])
        #expect(measurement.median == 5)
        #expect(measurement.p95 == 10)
        #expect(measurement.max == 10)
    }

    @Test func aResultIsFlaggedOverBudgetOrWhenClearlySlowerThanTheBaseline() {
        let fast = BenchResult(name: "x", samples: [10, 10, 10])
        let slower = BenchResult(name: "x", samples: [13, 13, 13])
        let barely = BenchResult(name: "x", samples: [10.5, 10.5, 10.5])
        let tiny = BenchResult(name: "x", samples: [0.5, 0.5])
        let tinyBaseline = BenchResult(name: "x", samples: [0.2, 0.2])
        #expect(Report.verdict(slower, fast) == "regressed")
        #expect(Report.verdict(barely, fast) == nil, "within 20%")
        #expect(Report.verdict(tiny, tinyBaseline) == nil, "under a millisecond of difference")
        #expect(Report.verdict(BenchResult(name: "x", samples: [20], budget: 16), nil) == "over budget")
    }

    @Test func measuringRunsTheWarmupUnmeasured() {
        var runs: [Int] = []
        let measurement = Bench.measure("count", iterations: 3, warmup: 2) { runs.append($0) }
        #expect(runs == [-1, -2, 0, 1, 2])
        #expect(measurement.samples.count == 3)
    }
}
