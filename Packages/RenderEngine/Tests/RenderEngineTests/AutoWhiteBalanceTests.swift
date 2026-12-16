import CoreImage
import EditModel
@testable import RenderEngine
import simd
import Testing

struct AutoWhiteBalanceTests {
    private let context = CIContext(options: [.useSoftwareRenderer: true])
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    /// A patch of a scene, by its reflectance (linear) and the share of the image's width it takes.
    private typealias Patch = (color: SIMD3<Double>, share: Double)

    /// The patches side by side, from the left, seen under `light`: each reflectance times the light,
    /// as a camera without white balance records it. Values are clipped at `clip` when given, as a
    /// sensor is.
    private func scene(_ patches: [Patch], under light: SIMD3<Double>, clip: Double? = nil, size: CGSize = CGSize(width: 400, height: 300)) -> CIImage {
        var image = CIImage.empty()
        var x = 0.0
        for patch in patches {
            var color = patch.color * light
            if let clip {
                color = simd_min(color, SIMD3(repeating: clip))
            }
            let width = patch.share * size.width
            let rect = CGRect(x: x, y: 0, width: width, height: size.height)
            image = CIImage(color: CIColor(red: color.x, green: color.y, blue: color.z, alpha: 1, colorSpace: linear)!).cropped(to: rect).composited(over: image)
            x += width
        }
        return image.cropped(to: CGRect(origin: .zero, size: size))
    }

    /// How far a color is from gray: its widest gap between channels, as a share of its lightness.
    private func cast(of color: SIMD3<Double>) -> Double {
        (color.max() - color.min()) / ((color.x + color.y + color.z) / 3)
    }

    /// What the pipeline makes of a color with `setting`.
    private func balanced(_ color: SIMD3<Double>, with setting: WhiteBalance.Setting) -> SIMD3<Double> {
        let pixel = CIImage(color: CIColor(red: color.x, green: color.y, blue: color.z, alpha: 1, colorSpace: linear)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let output = RenderPipeline.apply(AdjustmentSet(temperature: setting.temperature, tint: setting.tint), to: pixel)
        var values = [Float](repeating: 0, count: 4)
        context.render(output, toBitmap: &values, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return SIMD3(Double(values[0]), Double(values[1]), Double(values[2]))
    }

    private let gray = SIMD3(0.18, 0.18, 0.18)
    private let shade = SIMD3(0.82, 0.95, 1.0)
    private let tungstenish = SIMD3(1.0, 0.86, 0.68)

    @Test(arguments: [SIMD3(0.82, 0.95, 1.0), SIMD3(1.0, 0.86, 0.68), SIMD3(0.92, 1.0, 0.9)])
    func theGraysOfASceneComeOutGray(light: SIMD3<Double>) throws {
        let photo = scene([(SIMD3(0.5, 0.12, 0.1), 0.2), (gray, 0.2), (SIMD3(0.1, 0.3, 0.12), 0.2),
                           (SIMD3(0.6, 0.6, 0.6), 0.2), (SIMD3(0.12, 0.15, 0.45), 0.2)], under: light)
        let setting = try #require(WhiteBalance.automatic(photo, context: context))
        #expect(cast(of: balanced(gray * light, with: setting)) < 0.02, "was \(cast(of: gray * light))")
    }

    @Test func aLargeColoredAreaDoesNotPullTheBalance() throws {
        // A lawn over most of the photo, a gray path, the sky's white clouds, in the shade.
        let lawn = SIMD3(0.08, 0.3, 0.06)
        let photo = scene([(lawn, 0.7), (gray, 0.15), (SIMD3(0.7, 0.7, 0.7), 0.15)], under: shade)
        let setting = try #require(WhiteBalance.automatic(photo, context: context))
        #expect(cast(of: balanced(gray * shade, with: setting)) < 0.02)

        // A plain average of the whole image would have turned the lawn gray, and the path magenta.
        var mean = SIMD3<Double>.zero
        for (color, share) in [(lawn, 0.7), (gray, 0.15), (SIMD3(0.7, 0.7, 0.7), 0.15)] {
            mean += color * shade * share
        }
        let grayWorld = try #require(WhiteBalance.neutralizing(mean))
        #expect(cast(of: balanced(gray * shade, with: grayWorld)) > 0.1)
    }

    @Test func clippedHighlightsAreLeftOut() throws {
        // A blown window, white whatever the light, next to gray walls under a warm light.
        let photo = scene([(SIMD3(5, 5, 5), 0.4), (gray, 0.3), (SIMD3(0.4, 0.4, 0.4), 0.3)], under: tungstenish, clip: 1)
        let setting = try #require(WhiteBalance.automatic(photo, context: context))
        #expect(setting.temperature < -0.1, "cooled")
        #expect(cast(of: balanced(gray * tungstenish, with: setting)) < 0.02)
    }

    @Test func aNeutralPhotoIsLeftAlone() throws {
        let photo = scene([(gray, 0.5), (SIMD3(0.6, 0.6, 0.6), 0.5)], under: SIMD3(1, 1, 1))
        let setting = try #require(WhiteBalance.automatic(photo, context: context))
        #expect(abs(setting.temperature) < 0.02 && abs(setting.tint) < 0.02)
    }

    @Test func nothingIsFoundInTheDark() {
        let photo = scene([(SIMD3(0.004, 0.003, 0.005), 1)], under: SIMD3(1, 1, 1))
        #expect(WhiteBalance.automatic(photo, context: context) == nil)
    }

    @Test func onlyWhatTheMaskHoldsCounts() throws {
        // The left half in the shade, the right half under a warm light; the mask holds the right.
        let left = scene([(gray, 0.25), (SIMD3(0.6, 0.6, 0.6), 0.25)], under: shade)
        let right = scene([(SIMD3(0, 0, 0), 0.5), (gray, 0.25), (SIMD3(0.6, 0.6, 0.6), 0.25)], under: tungstenish)
            .cropped(to: CGRect(x: 200, y: 0, width: 200, height: 300))
        let photo = right.composited(over: left)
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 200, y: 0, width: 200, height: 300))
            .composited(over: CIImage(color: .black)).cropped(to: photo.extent)

        let setting = try #require(WhiteBalance.automatic(photo, within: mask, context: context))
        #expect(setting.temperature < -0.1, "the warm half is cooled")
        #expect(cast(of: balanced(gray * tungstenish, with: setting)) < 0.02)
    }
}
