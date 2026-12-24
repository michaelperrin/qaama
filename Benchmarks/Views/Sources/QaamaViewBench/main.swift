import AppKit
import BenchKit

// The app's views, measured off screen. Never activated, no Dock icon: the windows never show and
// never take the focus while the maintainer works (see BenchWindow).
BenchApplication.shared.setActivationPolicy(.accessory)
TurnMonitor.shared.install()
Task {
    let status = await Runner.main(executable: "qaama-view-bench", scenarios: [
        EditorScenarios.scenario,
        InspectorDisplayCheck.scenario,
        GridScenarios.scenario,
        EditorOpenScenarios.scenario,
        EditorReturnScenarios.scenario,
        EditorLeaveEarlyCheck.scenario,
        WholeLibraryCheck.scenario,
        ArrivalScenarios.scenario,
        GridOnlyScenarios.scenario,
        SelectionScenarios.scenario,
        OrderScenarios.scenario,
        WindowZoomScenarios.scenario,
    ])
    exit(status)
}

NSApplication.shared.run()
