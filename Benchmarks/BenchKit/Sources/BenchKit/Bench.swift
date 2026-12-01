import Darwin
import Foundation

/// Measures code: wall-clock time per run with `ContinuousClock`, and the process's memory footprint
/// (what Activity Monitor shows), which is what a cache filled at every slider position makes grow.
public nonisolated enum Bench {
    /// Runs `body` `warmup` times unmeasured, then `iterations` times measured. `body` gets the index
    /// of the run, for scenarios that change a setting at each run (a slider position).
    public static func measure(_ name: String, iterations: Int = 20, warmup: Int = 2, budget: Double? = nil, detail: String = "",
                               _ body: (Int) throws -> Void) rethrows -> BenchResult
    {
        for index in 0 ..< warmup {
            try body(-1 - index)
        }
        let before = footprint()
        var samples: [Double] = []
        let clock = ContinuousClock()
        for index in 0 ..< iterations {
            let start = clock.now
            try body(index)
            samples.append(milliseconds(clock.now - start))
        }
        return BenchResult(name: name, samples: samples, budget: budget, footprintGrowth: megabytes(footprint() - before), detail: detail)
    }

    /// The same for asynchronous work.
    public static func measure(_ name: String, iterations: Int = 20, warmup: Int = 2, budget: Double? = nil, detail: String = "",
                               _ body: (Int) async throws -> Void) async rethrows -> BenchResult
    {
        for index in 0 ..< warmup {
            try await body(-1 - index)
        }
        let before = footprint()
        var samples: [Double] = []
        let clock = ContinuousClock()
        for index in 0 ..< iterations {
            let start = clock.now
            try await body(index)
            samples.append(milliseconds(clock.now - start))
        }
        return BenchResult(name: name, samples: samples, budget: budget, footprintGrowth: megabytes(footprint() - before), detail: detail)
    }

    /// A duration already measured by the scenario itself (a scan that runs once, a run-loop turn).
    public static func milliseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1000 + Double(attoseconds) / 1e15
    }

    /// The process's physical footprint, in bytes.
    public static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    static func megabytes(_ bytes: Int64) -> Double {
        Double(bytes) / 1_048_576
    }
}
