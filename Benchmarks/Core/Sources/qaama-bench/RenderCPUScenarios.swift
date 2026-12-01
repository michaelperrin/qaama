import BenchKit
import CoreImage
import EditModel
import Foundation
import RenderEngine

/// Scenario 2: what RenderEngine computes on the CPU when a slider moves, before any pixel: the
/// selective color cube (`ColorCube.data(for:)`, internal, reached through
/// `RenderPipeline.apply`, which only builds the graph), the color mask cube (`MaskRenderer`), and
/// the histograms computed once the sliders settle.
enum RenderCPUScenarios {
    static let iterations = 30

    static var all: [Scenario] {
        [
            Scenario("cpu/graph") { graphs() },
            Scenario("cpu/histograms") { try await histograms() },
        ]
    }

    /// Graph building alone, on a tiny image: Core Image is lazy, so what this costs is the Swift
    /// work done per slider move (cubes, curve tables, filter set-up).
    static func graphs() -> [BenchResult] {
        let tiny = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        func value(_ index: Int, _ range: ClosedRange<Double>) -> Double {
            Measure.value(Measure.position(index), of: iterations + 2, from: range.lowerBound, to: range.upperBound)
        }
        let exposure = Bench.measure("cpu/graph-exposure", iterations: iterations, budget: 16,
                                     detail: "RenderPipeline.apply graph for an exposure change, no rendering (reference)")
        { index in
            _ = RenderPipeline.apply(EditRecipe(exposure: value(index, -1 ... 1)), to: tiny)
        }
        let hsl = Bench.measure("cpu/hsl-cube-miss", iterations: iterations, budget: 16,
                                detail: "RenderPipeline.apply graph with a new HSL setting each time: ColorCube.data(for:) builds a 33^3 cube (cache miss)")
        { index in
            var adjustments = AdjustmentSet()
            var setting = HSL()
            setting[.blue] = HSLValue(hue: value(index, -1 ... 1), saturation: 0.3)
            adjustments.hsl = setting
            _ = RenderPipeline.apply(adjustments, to: tiny)
        }
        var cached = AdjustmentSet()
        var setting = HSL()
        setting[.blue] = HSLValue(hue: 0.4)
        cached.hsl = setting
        let hslHit = Bench.measure("cpu/hsl-cube-hit", iterations: iterations, budget: 16,
                                   detail: "The same HSL setting each time, exposure moving: the cube comes from the cache")
        { index in
            cached.exposure = value(index, -1 ... 1)
            _ = RenderPipeline.apply(cached, to: tiny)
        }
        let curves = Bench.measure("cpu/curves-tables", iterations: iterations, budget: 16,
                                   detail: "RenderPipeline.apply graph with a new tone curve each time (256-sample tables)")
        { index in
            var adjustments = AdjustmentSet()
            let lift = value(index, -0.15 ... 0.15)
            adjustments.curves = Curves(rgb: ToneCurve(points: [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.3, y: 0.3 - lift / 2),
                                                                CurvePoint(x: 0.7, y: 0.7 + lift), CurvePoint(x: 1, y: 1)]))
            _ = RenderPipeline.apply(adjustments, to: tiny)
        }
        let colorMask = Bench.measure("cpu/color-mask-cube", iterations: iterations, budget: 16,
                                      detail: "MaskRenderer.render of a color range mask: a 17^3 cube built at every call, whether the range changed or not")
        { index in
            _ = MaskRenderer.render(Mask(components: [MaskComponent(kind: .color(ColorRange(hue: value(index, 180 ... 260))))]), reference: tiny)
        }
        return [exposure, hsl, hslHit, curves, colorMask]
    }

    /// The histograms the editor computes 80 ms after the last change, off the main actor: on the
    /// proxy's render, as the editor gives them.
    static func histograms() async throws -> [BenchResult] {
        let fixture = try PhotoFixture.shared()
        guard let proxy = fixture.source.proxy, let scale = fixture.source.proxyScale else { throw BenchSetupError("No proxy") }
        let recipe = { (index: Int) in
            EditRecipe(adjustments: AdjustmentSet(exposure: Measure.value(Measure.position(index), of: 12, from: -1, to: 1), contrast: 0.2))
        }
        let histogram = Bench.measure("cpu/histogram", iterations: 10, detail: "HistogramComputer.compute on the proxy's render (512 px sample), new exposure each time") { index in
            _ = HistogramComputer.compute(RenderPipeline.apply(recipe(index), to: proxy, geometry: nil, scale: scale, imageIsStable: true))
        }
        let hue = Bench.measure("cpu/hue-histogram", iterations: 10, detail: "HueHistogramComputer.compute on the proxy's render (160 px sample, pixels counted in Swift)") { index in
            _ = HueHistogramComputer.compute(RenderPipeline.apply(recipe(index), to: proxy, geometry: nil, scale: scale, imageIsStable: true))
        }
        return [histogram, hue]
    }
}
