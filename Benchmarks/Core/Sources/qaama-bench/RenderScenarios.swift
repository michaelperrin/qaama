import BenchKit
import CoreImage
import EditModel
import Foundation
import RenderEngine

/// Scenario 1: one slider moved through 32 positions, each rendered as the canvas draws it, for
/// every family of adjustment, on the 24 MP photo and on its 6 MP proxy. Mirrors
/// `EditorModel.renderPreview`: `RenderPipeline.apply` with the proxy's `scale`, `imageIsStable`
/// when the source is the decoded original or its proxy, then `ClippingOverlay.apply`, then the
/// draw. Each family gets a fresh context, so its footprint growth is its own; the two warmup
/// positions pay the decoding.
enum RenderScenarios {
    static let positions = 30
    static let warmup = 2
    /// The canvas a 24 MP photo fills at Fit in a large window, as in the plan's measurements.
    static let canvasSize = (width: 3000, height: 2000)

    /// One slider: the recipe at each value, and where the slider runs.
    struct Family {
        var name: String
        var range: ClosedRange<Double>
        /// Only rendered at full resolution: what the proxy never serves (noise reduction, retouches).
        var fullOnly = false
        /// The recipe carries noise reduction: the source is decoded again per position.
        var denoisesSource = false
        /// Marks the pipeline's input, made per position, as a cached intermediate (the control).
        var cachesPerPosition = false
        var recipe: (Double) -> EditRecipe
    }

    static func global(_ change: @escaping (inout AdjustmentSet, Double) -> Void) -> (Double) -> EditRecipe {
        { value in
            var adjustments = AdjustmentSet()
            change(&adjustments, value)
            return EditRecipe(adjustments: adjustments)
        }
    }

    static func masked(_ kind: @escaping (Double) -> MaskKind) -> (Double) -> EditRecipe {
        { value in
            var recipe = EditRecipe.identity
            recipe.layers.append(AdjustmentLayer(mask: Mask(components: [MaskComponent(kind: kind(value))]),
                                                 adjustments: AdjustmentSet(exposure: 0.6, saturation: -0.3)))
            return recipe
        }
    }

    static func families(lutName: String, retouch: Retouch) -> [Family] {
        [
            Family(name: "white-balance", range: -0.6 ... 0.6, recipe: global { $0.temperature = $1; $0.tint = 0.1 }),
            Family(name: "exposure", range: -1 ... 1, recipe: global { $0.exposure = $1 }),
            // A new gain table at each position, the whites set too.
            Family(name: "brightness-whites", range: -0.8 ... 0.8, recipe: global { $0.brightness = $1; $0.whites = 0.3 }),
            Family(name: "contrast", range: -0.6 ... 0.6, recipe: global { $0.contrast = $1 }),
            Family(name: "tone-curve", range: -0.15 ... 0.15, recipe: global { adjustments, value in
                adjustments.curves = Curves(rgb: ToneCurve(points: [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.3, y: 0.3 - value / 2),
                                                                    CurvePoint(x: 0.7, y: 0.7 + value), CurvePoint(x: 1, y: 1)]))
            }),
            Family(name: "hsl", range: -1 ... 1, recipe: global { adjustments, value in
                var hsl = HSL()
                hsl[.blue] = HSLValue(hue: value, saturation: 0.3)
                hsl[.orange] = HSLValue(luminance: 0.2)
                adjustments.hsl = hsl
            }),
            Family(name: "clarity", range: 0.05 ... 1, recipe: global { $0.clarity = $1 }),
            Family(name: "texture", range: 0.05 ... 1, recipe: global { $0.texture = $1 }),
            // One slider of a range moved, the other ranges and the other band set: both bands at work.
            Family(name: "selective-clarity", range: 0.05 ... 1, recipe: global {
                $0.selectiveClarity = SelectiveClarity(shadows: .init(texture: $1, clarity: 0.4), midtones: .init(clarity: -0.3),
                                                       highlights: .init(texture: -0.5))
            }),
            Family(name: "dehaze", range: 0.05 ... 1, recipe: global { $0.dehaze = $1 }),
            // As measured in the plan on 1/12/2026: exposure moved with Dehaze on.
            Family(name: "exposure-with-dehaze", range: -1 ... 1, recipe: global { $0.exposure = $1; $0.dehaze = 0.5 }),
            Family(name: "sharpness", range: 0.05 ... 1, recipe: global { $0.sharpness = $1 }),
            Family(name: "vignette", range: -1 ... -0.1, recipe: global { $0.vignette = Vignette(amount: $1) }),
            Family(name: "grain", range: 0.05 ... 1, recipe: global { $0.grain = $1 }),
            Family(name: "lut", range: 0.05 ... 1, recipe: global { $0.lut = LUT(name: lutName, intensity: $1) }),
            Family(name: "color-mask", range: 180 ... 260, recipe: masked { .color(ColorRange(hue: $0)) }),
            Family(name: "linear-mask", range: 0.3 ... 0.9, recipe: masked { .linearGradient(LinearGradientMask(end: UnitPoint2D(x: 0.5, y: $0))) }),
            Family(name: "radial-mask", range: 0.3 ... 0.7, recipe: masked { .radialGradient(RadialGradientMask(center: UnitPoint2D(x: $0, y: 0.5))) }),
            Family(name: "denoise", range: 0.05 ... 1, fullOnly: true, denoisesSource: true, recipe: global { $0.denoise = Denoise(luminance: $1, color: 0.3) }),
            // Noise reduction settled, another slider moved: the denoised image is the same object
            // from one position to the next, as `EditorModel.denoisedImage(of:for:)` hands it out.
            Family(name: "exposure-on-denoised", range: -1 ... 1, fullOnly: true, denoisesSource: true,
                   recipe: global { $0.exposure = $1; $0.denoise = Denoise(luminance: 0.5, color: 0.3) }),
            // A control, not something the app does: an image made per position and marked as an
            // intermediate to cache, the mistake the plan fixed twice. Its footprint must grow, or
            // the footprint measured doesn't see Core Image's cache.
            Family(name: "control-cached-per-position", range: -1 ... 1, fullOnly: true, cachesPerPosition: true, recipe: global { $0.exposure = $1 }),
            Family(name: "retouch-exposure", range: -1 ... 1, fullOnly: true, recipe: { value in
                var recipe = EditRecipe(adjustments: AdjustmentSet(exposure: value))
                recipe.retouches = [retouch]
                return recipe
            }),
        ]
    }

    /// A stroke across a few percent of the photo.
    static let retouch = Retouch(points: (0 ..< 12).map { UnitPoint2D(x: 0.4 + Double($0) * 0.01, y: 0.5 + Double($0 % 3) * 0.005) }, radius: 0.012)

    /// One scenario per family, so `--filter render/hsl` runs one.
    static var all: [Scenario] {
        families(lutName: "", retouch: retouch).map { family in
            Scenario("render/\(family.name)") { try await run(family.name) }
        }
    }

    static func run(_ name: String) async throws -> [BenchResult] {
        let fixture = try PhotoFixture.shared()
        let source = fixture.source
        guard let proxy = source.proxy, let proxyScale = source.proxyScale else { throw BenchSetupError("No proxy") }
        guard let family = families(lutName: fixture.lutName, retouch: retouch).first(where: { $0.name == name }) else { return [] }
        // Filled once, as the editor does when the stroke ends.
        let stroke = retouch
        let fills: [UUID: CIImage] = family.name.hasPrefix("retouch")
            ? await Task.detached { RetouchRenderer.resolveAll([stroke], image: source.image) }.value
            : [:]
        let luts = fixture.luts

        var results: [BenchResult] = []
        for full in [true, false] where full || !family.fullOnly {
            // What the scenario before left in memory is gone before this one is measured.
            try? await Task.sleep(for: .milliseconds(300))
            let canvas = try OffscreenCanvas(width: canvasSize.width, height: canvasSize.height)
            defer { canvas.context.clearCaches() }
            let image = full ? source.image : proxy
            let scale = full ? 1 : proxyScale
            var denoised: (Denoise, CIImage)?
            let size = full ? "24mp" : "proxy"
            let detail = "\(family.name) over \(positions) positions, \(full ? "6000x4000 photo" : "3000x2000 proxy") into a \(canvasSize.width)x\(canvasSize.height) Metal texture"
            let result = try Bench.measure("render/\(family.name)-\(size)", iterations: positions, warmup: warmup, budget: 16, detail: detail) { index in
                let value = Measure.value(Measure.position(index, warmup: warmup), of: positions + warmup,
                                          from: family.range.lowerBound, to: family.range.upperBound)
                let recipe = family.recipe(value)
                var input = image
                if family.denoisesSource, let denoise = recipe.sourceDenoise {
                    if let denoised, denoised.0 == denoise {
                        input = denoised.1
                    } else {
                        input = source.image(denoise: denoise)
                        denoised = (denoise, input)
                    }
                }
                if family.cachesPerPosition {
                    input = input.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: value / 4]).insertingIntermediate(cache: true)
                }
                let shown = RenderPipeline.apply(recipe, to: input, geometry: recipe.geometry, masks: [:], fills: fills, luts: luts,
                                                 scale: scale, imageIsStable: input === source.image || input === source.proxy)
                try canvas.draw(ClippingOverlay.apply([], to: shown))
            }
            results.append(result)
        }
        return results
    }
}
