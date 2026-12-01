import BenchKit
import EditModel
import EditorKit
import Foundation
import LibraryKit
import RenderEngine
import SwiftUI

/// What one position of a slider costs the main thread while the inspector is on screen: the
/// audit's suspicion is that the whole adjustments Form is evaluated again at each one
/// (`Qaama/Editor/AdjustmentsInspector.swift`). Measured on the same model four ways, from nothing
/// on screen to the whole editor, so the difference between two tells what a part costs.
enum EditorScenarios {
    static let ticks = 60
    static let photoSize = (width: 6000, height: 4000)

    static var scenario: Scenario {
        Scenario("editor") {
            var results: [BenchResult] = []
            let folder = FileManager.default.temporaryDirectory.appending(path: "qaama-view-bench-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let luts = LUTLibrary(directory: folder.appending(path: "LUTs"))
            let presets = PresetStore(directory: folder.appending(path: "Presets"))
            let source = ScaleLibrarySource(count: 3, months: 1, imageWidth: photoSize.width, imageHeight: photoSize.height)
            let detail = "\(photoSize.width)x\(photoSize.height) generated photo, Exposure moved \(ticks) times as a drag does"

            // 1. The model alone: the preview's pipeline and the histograms it schedules.
            let bare = try await openModel(source: source, luts: luts)
            results += await ticks("editor/model-only", model: bare, detail: "\(detail); no view")
            bare.close()

            // 2. One slider bound the way the inspector binds it, in a Form of its own.
            let lone = try await openModel(source: source, luts: luts)
            let loneWindow = BenchWindow(size: NSSize(width: EditorInspector.width, height: 200)) { LoneSlider(model: lone) }
            await TurnMonitor.shared.settle(quiet: .milliseconds(200))
            results += await ticks("editor/lone-slider", model: lone, detail: "\(detail); one AdjustmentSlider in a Form")
            loneWindow.close()
            lone.close()

            // 2b. The inspector's pieces one at a time.
            results += try await InspectorPieces.results(source: source, luts: luts) { try await openModel(source: source, luts: luts) }

            // 3. The real adjustments inspector at the column's width.
            let inspected = try await openModel(source: source, luts: luts)
            let inspectorWindow = BenchWindow(size: NSSize(width: EditorInspector.width, height: 900)) {
                AdjustmentsInspector(model: inspected, presets: presets, luts: LUTStore(library: luts))
            }
            await TurnMonitor.shared.settle(quiet: .milliseconds(300))
            results += await ticks("editor/inspector", model: inspected, detail: "\(detail); AdjustmentsInspector 280x900")
            await results.append(drag("editor/inspector-drag-60hz", model: inspected, detail: "\(detail); AdjustmentsInspector 280x900"))
            inspectorWindow.close()
            inspected.close()

            // 4. The whole editor: canvas, toolbar, bottom bar and the inspector column.
            let session = EditorSession(assetID: ScaleLibrarySource.id(0), source: source)
            let editorWindow = BenchWindow(size: NSSize(width: 1440, height: 900), toolbar: true) { EditorView(session: session) }
            let deadline = ContinuousClock.now + .seconds(8)
            while session.settledModel == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            await TurnMonitor.shared.settle(quiet: .milliseconds(300))
            if session.settledModel != nil {
                results += await ticks("editor/whole-editor", model: session.model, detail: "\(detail); EditorView 1440x900")
                await results.append(drag("editor/whole-editor-drag-60hz", model: session.model, detail: "\(detail); EditorView 1440x900"))
            } else {
                print("editor/whole-editor: the session never settled off screen, not measured")
            }
            session.close()
            editorWindow.close()
            return results
        }
    }

    private static func openModel(source: ScaleLibrarySource, luts: LUTLibrary) async throws -> EditorModel {
        let model = EditorModel(assetID: ScaleLibrarySource.id(0), source: source, renderer: CanvasRenderer(), luts: luts)
        await model.open()
        guard model.isOpen else { throw BenchError.notOpened(model.statusMessage ?? "") }
        await TurnMonitor.shared.settle(quiet: .milliseconds(200))
        return model
    }

    /// The value a slider binding writes at position `index` of the drag.
    private static func move(_ model: EditorModel, to index: Int) {
        let value = 0.025 * Double(index % ticks + 1)
        // As `AdjustmentsInspector.adjustment(_:)` writes it.
        model.adjustments[keyPath: \AdjustmentSet.exposure] = value == 0 ? nil : value
    }

    /// Each position on its own, waiting for the main thread to be idle in between: the turn the
    /// change runs in, then the worst of the turns after it (the histograms landing, 80 ms later).
    private static func ticks(_ name: String, model: EditorModel, detail: String) async -> [BenchResult] {
        var own: [Double] = []
        var after: [Double] = []
        for index in 0 ..< ticks {
            let turns = await TurnMonitor.shared.measure(quiet: .milliseconds(150)) { move(model, to: index) }
            own.append(turns.durations.first ?? 0)
            after.append(turns.durations.dropFirst().max() ?? 0)
        }
        model.commitChange()
        return [
            BenchResult(name: "\(name).tick", samples: own, budget: 16, detail: "\(detail); main-thread turn of the change itself"),
            BenchResult(name: "\(name).after", samples: after, detail: "\(detail); worst later turn (histograms landing)"),
        ]
    }

    /// The positions one frame apart (16 ms), as a drag gives them: each busy turn of the drag.
    private static func drag(_ name: String, model: EditorModel, detail: String) async -> BenchResult {
        let clock = ContinuousClock()
        let start = clock.now
        let turns = await TurnMonitor.shared.measureFrames(ticks, interval: .milliseconds(16)) { index in move(model, to: index) }
        let wall = Bench.milliseconds(clock.now - start)
        model.commitChange()
        let work = turns.durations.filter { $0 > 1 }
        return BenchResult(name: name, samples: work.isEmpty ? [0] : work, budget: 16,
                           detail: "\(detail); every main-thread turn over 1 ms during a \(ticks)-frame drag at 60 Hz, then until idle; busy \(String(format: "%.0f", turns.busy)) of \(String(format: "%.0f", wall)) ms")
    }
}

/// A single slider, bound to the model as the inspector binds its own: the reference for what the
/// rest of the Form adds.
private struct LoneSlider: View {
    @Bindable var model: EditorModel

    var body: some View {
        Form {
            Section {
                AdjustmentSlider(title: "Exposure", value: Binding(
                    get: { model.adjustments.exposure ?? 0 },
                    set: { model.adjustments.exposure = $0 == 0 ? nil : $0 }
                ), range: AdjustmentSet.range(of: \.exposure), unit: "EV", onEditingEnded: model.commitChange)
            }
        }
        .formStyle(.grouped)
    }
}

enum BenchError: LocalizedError {
    case notOpened(String)
    case notReached(String)

    var errorDescription: String? {
        switch self {
        case let .notOpened(message): "The photo didn't open: \(message)"
        case let .notReached(what): "Couldn't reach \(what) in the window"
        }
    }
}
