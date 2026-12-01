import Foundation

/// One thing a benchmark executable measures, giving one measurement or several (one per size).
public struct Scenario: Sendable {
    public var name: String
    public var run: @MainActor @Sendable () async throws -> [BenchResult]

    public init(_ name: String, run: @escaping @MainActor @Sendable () async throws -> [BenchResult]) {
        self.name = name
        self.run = run
    }
}

/// Runs scenarios, prints a table with each result against its budget and the baseline, and writes
/// the report as JSON.
///
/// Arguments: `--filter <text>` runs the scenarios whose name contains it; `--save-baseline` makes
/// this run the baseline; `--baseline <path>` and `--output <path>` replace the default paths,
/// `Benchmarks/baselines/<executable>-<configuration>.json` and
/// `Benchmarks/results/<executable>-<configuration>.json` under `--root` (the current directory by
/// default). The exit status is 1 when a result went over its budget or regressed.
public enum Runner {
    /// How much slower than the baseline, and by how many milliseconds at least, counts as a regression:
    /// below a millisecond, the noise of a run dominates.
    public static let regressionRatio = 1.2
    public static let regressionFloor = 1.0

    @MainActor
    public static func main(executable: String, scenarios: [Scenario]) async -> Int32 {
        let arguments = Arguments(CommandLine.arguments.dropFirst())
        let configuration = Self.configuration
        let root = URL(filePath: arguments.value(of: "--root") ?? FileManager.default.currentDirectoryPath)
        let baselineURL = arguments.value(of: "--baseline").map { URL(filePath: $0) }
            ?? root.appending(path: "Benchmarks/baselines/\(executable)-\(configuration).json")
        let outputURL = arguments.value(of: "--output").map { URL(filePath: $0) }
            ?? root.appending(path: "Benchmarks/results/\(executable)-\(configuration).json")
        let selected = scenarios.filter { scenario in arguments.value(of: "--filter").map { scenario.name.contains($0) } ?? true }
        print("\(executable), \(configuration) build, \(selected.count) of \(scenarios.count) scenarios\n")

        var results: [BenchResult] = []
        var failed = false
        for scenario in selected {
            do {
                let measured = try await scenario.run()
                measured.forEach { print(Report.line($0, baseline: nil)) }
                results += measured
            } catch {
                print("\(scenario.name): FAILED \(error.localizedDescription)")
                failed = true
            }
        }
        let report = BenchReport(configuration: configuration, machine: machine, results: results)
        let baseline = (try? Data(contentsOf: baselineURL)).flatMap { try? JSONDecoder().decode(BenchReport.self, from: $0) }
        print("\n" + Report.table(report, baseline: baseline))

        do {
            try write(report, to: outputURL)
            if arguments.has("--save-baseline") {
                // A filtered run only replaces the results it measured.
                var merged = baseline?.results.filter { old in !results.contains { $0.name == old.name } } ?? []
                merged += results
                try write(BenchReport(configuration: configuration, machine: machine, results: merged.sorted { $0.name < $1.name }), to: baselineURL)
                print("Baseline saved to \(baselineURL.path(percentEncoded: false))")
            }
        } catch {
            print("Report not written: \(error.localizedDescription)")
            failed = true
        }
        let flagged = Report.flagged(report, baseline: baseline)
        return failed || !flagged.isEmpty ? 1 : 0
    }

    static var configuration: String {
        #if DEBUG
            "debug"
        #else
            "release"
        #endif
    }

    static var machine: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let name = String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return "\(name), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    private static func write(_ report: BenchReport, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: url)
    }
}

/// The command line, as flags and `--name value` pairs.
struct Arguments {
    private let list: [String]

    init(_ list: some Sequence<String>) {
        self.list = Array(list)
    }

    func has(_ flag: String) -> Bool {
        list.contains(flag)
    }

    func value(of option: String) -> String? {
        guard let index = list.firstIndex(of: option), list.indices.contains(index + 1) else { return nil }
        return list[index + 1]
    }
}

/// The text a run prints.
public nonisolated enum Report {
    /// The results over their budget, and those slower than the baseline (see `Runner.regressionRatio`).
    public static func flagged(_ report: BenchReport, baseline: BenchReport?) -> [String] {
        report.results.compactMap { result in
            let reference = baseline?.results.first { $0.name == result.name }
            return verdict(result, reference) == nil ? nil : result.name
        }
    }

    static func verdict(_ result: BenchResult, _ reference: BenchResult?) -> String? {
        if result.isOverBudget {
            return "over budget"
        }
        if let reference, result.median > reference.median * Runner.regressionRatio, result.median - reference.median > Runner.regressionFloor {
            return "regressed"
        }
        return nil
    }

    public static func line(_ result: BenchResult, baseline: BenchResult?) -> String {
        var parts = [result.name, "median \(format(result.median))", "p95 \(format(result.p95))", "max \(format(result.max))"]
        if let budget = result.budget {
            parts.append("budget \(format(budget))")
        }
        if let growth = result.footprintGrowth, abs(growth) >= 1 {
            parts.append(String(format: "memory %+.0f MB", growth))
        }
        if let baseline {
            parts.append(String(format: "baseline %@ (%+.0f%%)", format(baseline.median), (result.median / Swift.max(baseline.median, 0.001) - 1) * 100))
        }
        if let verdict = verdict(result, baseline) {
            parts.append("<< \(verdict.uppercased())")
        }
        return parts.joined(separator: "  ")
    }

    public static func table(_ report: BenchReport, baseline: BenchReport?) -> String {
        let lines = report.results.map { result in line(result, baseline: baseline?.results.first { $0.name == result.name }) }
        let flagged = flagged(report, baseline: baseline)
        let summary = flagged.isEmpty ? "Nothing over budget or regressed." : "Flagged: \(flagged.joined(separator: ", "))"
        let against = baseline.map { "Baseline: \($0.machine)" } ?? "No baseline yet: run again with --save-baseline."
        return (lines + ["", summary, against]).joined(separator: "\n")
    }

    static func format(_ milliseconds: Double) -> String {
        milliseconds >= 100 ? String(format: "%.0f ms", milliseconds) : String(format: "%.1f ms", milliseconds)
    }
}
