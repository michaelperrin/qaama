import BenchKit
import Foundation

/// The packages' benchmark. Run from Benchmarks/Core:
///   swift run qaama-bench --root ../.. [--filter render/hsl] [--save-baseline]
///   swift run -c release qaama-bench --root ../.. [--save-baseline]
let scenarios = RenderScenarios.all + RenderCPUScenarios.all + EditorScenarios.all + RetouchScenarios.all
    + LibraryScenarios.all + ExportScenarios.all
let status = await Runner.main(executable: "qaama-bench", scenarios: scenarios)
PhotoFixture.cleanUp()
exit(status)
