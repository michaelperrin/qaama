import BenchKit
import EditModel
import EditorKit
import Foundation
import RenderEngine

/// Scenario 3: what a slider move costs the editor on the main actor before the canvas takes
/// over: the recipe's `didSet`, `renderPreview` building the graph (and, when a color mask or the
/// mixer is in the recipe, their cubes), the hue histogram's upstream graph, the scheduling of
/// the histograms; then a save made in the middle of a gesture against one made at rest.
///
/// The model has a real `CanvasRenderer` without a view: setting its image draws nothing, so the
/// time measured stops where the GPU work would start. Without a view the canvas asks for no
/// particular scale, and the settled model shows the proxy, as at Fit.
enum EditorScenarios {
    static let iterations = 30

    static var all: [Scenario] {
        [
            Scenario("editor/slider") { try await slider() },
            Scenario("editor/save") { try await save() },
        ]
    }

    /// An open, settled model on the shared photo, starting from `recipe`.
    static func openModel(_ recipe: EditRecipe, autosaveDelay: Duration = .seconds(600)) async throws -> (EditorModel, StubSource) {
        let fixture = try PhotoFixture.shared()
        let source = try StubSource(imageURL: fixture.url, recipeData: recipe.isIdentity ? nil : recipe.jsonData(), pixelSize: Fixtures.photoSize)
        let model = EditorModel(assetID: "bench", source: source, renderer: CanvasRenderer(), luts: fixture.luts, autosaveDelay: autosaveDelay)
        await model.open()
        guard model.isOpen else { throw BenchSetupError("The editor didn't open the photo: \(model.statusMessage ?? "no message")") }
        model.settle()
        // The proxy decoded into pixels of the model's own, as after a moment on the photo.
        await Measure.until(timeout: .seconds(10)) { model.sourceImage?.holdsProxyPixels == true }
        return (model, source)
    }

    static func slider() async throws -> [BenchResult] {
        var results: [BenchResult] = []
        func value(_ index: Int, _ range: ClosedRange<Double>) -> Double {
            Measure.value(Measure.position(index), of: iterations + 2, from: range.lowerBound, to: range.upperBound)
        }

        do {
            let (model, _) = try await openModel(EditRecipe(adjustments: AdjustmentSet(contrast: 0.2)))
            defer { model.close() }
            results.append(Bench.measure("editor/exposure-move", iterations: iterations, budget: 16,
                                         detail: "model.adjustments.exposure set, as the slider does: didSet, graph on the proxy, hue histogram upstream graph, scheduling")
            { index in
                model.adjustments.exposure = value(index, -1 ... 1)
                })
            results.append(Bench.measure("editor/hsl-move", iterations: iterations, budget: 16,
                                         detail: "the mixer's blue hue moved: a new 33^3 cube per move, built on the main actor")
            { index in
                var hsl = model.adjustments.hsl ?? HSL()
                hsl[.blue] = HSLValue(hue: value(index, -1 ... 1))
                model.adjustments.hsl = hsl
                })
            results.append(Bench.measure("editor/commit", iterations: iterations, warmup: 2,
                                         detail: "commitChange() after a move: action name, undo stack, save scheduling")
            { index in
                model.adjustments.exposure = value(index, -1 ... 1)
                model.commitChange()
                })
        }

        do {
            var recipe = EditRecipe(adjustments: AdjustmentSet(contrast: 0.2))
            recipe.layers.append(AdjustmentLayer(mask: Mask(components: [MaskComponent(kind: .color(ColorRange(hue: 210)))]),
                                                 adjustments: AdjustmentSet(exposure: 0.5)))
            let (model, _) = try await openModel(recipe)
            defer { model.close() }
            results.append(Bench.measure("editor/exposure-move-color-mask", iterations: iterations, budget: 16,
                                         detail: "global exposure moved with a color-range mask layer in the recipe: its 17^3 cube is rebuilt by every render")
            { index in
                model.adjustments.exposure = value(index, -1 ... 1)
                })
        }
        return results
    }

    /// A save renders the full-size JPEG off the main actor; in the middle of a gesture the recipe
    /// saved is not the one on screen, so its retouch fills and model masks are computed again.
    static func save() async throws -> [BenchResult] {
        var recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 0.2))
        recipe.retouches = [RenderScenarios.retouch]
        recipe.layers.append(AdjustmentLayer(mask: Mask(components: [MaskComponent(kind: .subject(instances: nil))]),
                                             adjustments: AdjustmentSet(exposure: 0.4)))
        let (model, source) = try await openModel(recipe)
        defer { model.close() }
        await Measure.until(timeout: .seconds(60)) { model.retouchFills.count == 1 && model.pendingMaskCount == 0 }
        let detail = "24 MP, one retouch and one subject mask layer, rendered to JPEG through the stub source"
        var exposure = 0.2
        let idle = await Measure.run("editor/save-at-rest", iterations: 4, warmup: 1, detail: "saveChanges() right after a commit: the fills and masks on screen are reused; \(detail)") { _ in
            exposure += 0.01
            model.adjustments.exposure = exposure
            model.commitChange()
            await model.saveChanges()
        }
        let during = await Measure.run("editor/save-during-gesture", iterations: 4, warmup: 1,
                                       detail: "saveChanges() while the slider has moved past the last commit: fills and masks computed again; \(detail)")
        { _ in
            exposure += 0.01
            model.adjustments.exposure = exposure
            model.commitChange()
            model.adjustments.exposure = exposure + 0.005
            await model.saveChanges()
        }
        guard source.saves >= 10 else { throw BenchSetupError("Only \(source.saves) saves were written") }
        return [idle, during]
    }
}
