import CoreImage
import EditModel
@testable import RenderEngine
import simd
import Testing

struct WhiteBalanceTests {
    private let context = CIContext(options: [.useSoftwareRenderer: true])
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    /// An image of one color, given in linear light as the pipeline holds it.
    private func image(of color: SIMD3<Double>, size: CGFloat = 1) -> CIImage {
        CIImage(color: CIColor(red: color.x, green: color.y, blue: color.z, alpha: 1, colorSpace: linear)!)
            .cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    }

    /// The color at the origin of an image, in linear light.
    private func color(of image: CIImage) -> SIMD3<Double> {
        var pixel = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
    }

    /// How far a color is from gray: its widest gap between channels, as a share of its lightness.
    private func cast(of color: SIMD3<Double>) -> Double {
        (color.max() - color.min()) / ((color.x + color.y + color.z) / 3)
    }

    @Test(arguments: [
        SIMD3(0.42, 0.50, 0.61), // a cool cast, as in the shade
        SIMD3(0.55, 0.50, 0.44), // a warm one
        SIMD3(0.50, 0.56, 0.48), // green, as under fluorescent light
        SIMD3(0.21, 0.18, 0.20), // magenta, in the dark tones
        SIMD3(1.30, 1.15, 1.05), // brighter than white, kept by a RAW
    ])
    func theSettingFoundTurnsThePickedColorGrayInThePipeline(picked: SIMD3<Double>) throws {
        let setting = try #require(WhiteBalance.neutralizing(picked))
        #expect(abs(setting.temperature) < 1 && abs(setting.tint) < 1, "within the sliders")
        let adjustments = AdjustmentSet(temperature: setting.temperature, tint: setting.tint)
        let balanced = color(of: RenderPipeline.apply(adjustments, to: image(of: picked)))
        #expect(cast(of: balanced) < 0.01, "was \(cast(of: picked))")
    }

    @Test func aGrayIsLeftAlone() throws {
        let setting = try #require(WhiteBalance.neutralizing(SIMD3(0.3, 0.3, 0.3)))
        #expect(setting == WhiteBalance.Setting(temperature: 0, tint: 0))
    }

    @Test func aCastBeyondTheSlidersGetsAsCloseAsTheyGo() throws {
        // Daylight film under tungsten light: far warmer than the temperature slider cools.
        let picked = SIMD3(0.80, 0.42, 0.14)
        let setting = try #require(WhiteBalance.neutralizing(picked))
        #expect(setting.temperature == -1)
        #expect((-1 ... 1).contains(setting.tint))
        let balanced = color(of: RenderPipeline.apply(AdjustmentSet(temperature: setting.temperature, tint: setting.tint), to: image(of: picked)))
        #expect(cast(of: balanced) < cast(of: picked) * 0.8)
    }

    @Test func nothingIsReadFromTheDarkOrFromOutsideTheImage() {
        #expect(WhiteBalance.neutralizing(SIMD3(0.001, 0.002, 0.001)) == nil)
        let photo = image(of: SIMD3(0.4, 0.5, 0.6), size: 16)
        #expect(WhiteBalance.neutralizing(photo, around: CGPoint(x: 20, y: 8), radius: 2, context: context) == nil)
        #expect(WhiteBalance.neutralizing(photo, around: CGPoint(x: 8, y: 8), radius: 2, context: context) != nil)
    }

    @Test func theColorReadIsTheAverageAroundThePoint() throws {
        // Two halves: the square read at the seam holds as much of each.
        let left = SIMD3(0.2, 0.4, 0.6), right = SIMD3(0.6, 0.4, 0.2)
        let photo = image(of: right, size: 16).cropped(to: CGRect(x: 8, y: 0, width: 8, height: 16))
            .composited(over: image(of: left, size: 16))
        let seam = try #require(WhiteBalance.color(of: photo, around: CGPoint(x: 8, y: 8), radius: 3, context: context))
        #expect(simd_distance(seam, SIMD3(0.4, 0.4, 0.4)) < 0.01)
        let inside = try #require(WhiteBalance.color(of: photo, around: CGPoint(x: 2.5, y: 8), radius: 1, context: context))
        #expect(simd_distance(inside, left) < 0.01)
        // At a corner the square is cut by the image's edge, not filled with what isn't there.
        let corner = try #require(WhiteBalance.color(of: photo, around: CGPoint(x: 0.5, y: 0.5), radius: 3, context: context))
        #expect(simd_distance(corner, left) < 0.01)
    }

    @Test func theUpstreamOfALayerIsTheLayersBeforeIt() {
        var recipe = EditRecipe(adjustments: AdjustmentSet(temperature: 0.4, exposure: 1))
        recipe.layers.append(AdjustmentLayer(mask: Mask(.linearGradient(LinearGradientMask())), adjustments: AdjustmentSet(tint: 0.3)))
        recipe.geometry = Geometry(angle: 2)
        let global = RenderPipeline.whiteBalanceUpstream(of: recipe, layerIndex: 0)
        #expect(global.layers.isEmpty && global.geometry == recipe.geometry, "the photo as decoded, in the frame shown")
        let masked = RenderPipeline.whiteBalanceUpstream(of: recipe, layerIndex: 1)
        #expect(masked.layers == [recipe.layers[0]])
    }
}
