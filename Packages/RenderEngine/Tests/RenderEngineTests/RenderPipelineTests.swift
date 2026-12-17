import CoreImage
import EditModel
@testable import RenderEngine
import Testing

struct RenderPipelineTests {
    private let context = CIContext(options: [.useSoftwareRenderer: true])

    /// Average color of a 1×1 render of the image, as RGB in 0…1.
    private func color(of image: CIImage) -> (r: Double, g: Double, b: Double) {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    private let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
    private let red = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))

    @Test func identityLeavesTheImageUntouched() {
        let output = RenderPipeline.apply(.identity, to: gray)
        #expect(output === gray)
    }

    @Test func positiveExposureBrightens() {
        let before = color(of: gray)
        let after = color(of: RenderPipeline.apply(EditRecipe(exposure: 1), to: gray))
        #expect(after.r > before.r + 0.1)
    }

    @Test func fullDesaturationGivesGray() {
        let after = color(of: RenderPipeline.apply(EditRecipe(saturation: -1), to: red))
        #expect(abs(after.r - after.g) < 0.02)
        #expect(abs(after.g - after.b) < 0.02)
    }

    @Test func disabledLayersAreSkipped() {
        var recipe = EditRecipe(exposure: 2)
        recipe.layers[0].isEnabled = false
        #expect(RenderPipeline.apply(recipe, to: gray) === gray)
    }

    @Test func warmerTemperatureRaisesRedOverBlue() {
        let neutral = color(of: gray)
        let warm = color(of: RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(temperature: 1)), to: gray))
        #expect(warm.r - warm.b > neutral.r - neutral.b + 0.05)
        let cool = color(of: RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(temperature: -1)), to: gray))
        #expect(cool.b - cool.r > neutral.b - neutral.r + 0.05)
    }

    @Test func shadowsLiftDarkTones() {
        let dark = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        let before = color(of: dark)
        let after = color(of: RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(shadows: 1)), to: dark))
        #expect(after.r > before.r + 0.03)
    }

    @Test func highlightsRecoverBrightTones() {
        let bright = CIImage(color: CIColor(red: 0.9, green: 0.9, blue: 0.9)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        let before = color(of: bright)
        let recovered = color(of: RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(highlights: -1)), to: bright))
        #expect(recovered.r < before.r - 0.03)
    }

    @Test func blackPointClipsOrLiftsTheDarkEnd() {
        let dark = CIImage(color: CIColor(red: 0.05, green: 0.05, blue: 0.05)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let deeper = color(of: RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(blackPoint: -1)), to: dark))
        #expect(deeper.r < 0.01, "the darkest tones become black")
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let lifted = color(of: RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(blackPoint: 1)), to: black))
        #expect(lifted.r > 0.1, "black turns into dark gray")
    }

    private func solid(_ value: Double) -> CIImage {
        CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func rendered(_ value: Double, _ adjustments: AdjustmentSet) -> Double {
        color(of: RenderPipeline.apply(EditRecipe(adjustments: adjustments), to: solid(value))).r
    }

    @Test func brightnessMovesTheMidtonesAndKeepsBlackAndWhite() {
        let middle = color(of: gray).r
        #expect(rendered(0.5, AdjustmentSet(brightness: 1)) > middle + 0.1)
        #expect(rendered(0.5, AdjustmentSet(brightness: -1)) < middle - 0.1)
        for amount in [-1.0, 1] {
            #expect(rendered(0, AdjustmentSet(brightness: amount)) < 0.01, "black stays black")
            #expect(rendered(1, AdjustmentSet(brightness: amount)) > 0.99, "white stays white")
        }
    }

    @Test func brightnessKeepsTheColors() throws {
        let linear = try #require(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        func channels(_ image: CIImage) -> [Float] {
            var pixel = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: linear)
            return pixel
        }
        let before = channels(red)
        for amount in [-0.6, 0.6] {
            let after = channels(RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(brightness: amount)), to: red))
            #expect(amount > 0 ? after[0] > before[0] + 0.05 : after[0] < before[0] - 0.05)
            #expect(abs(after[1] / after[0] - before[1] / before[0]) < 0.005, "one gain for the three channels")
        }
        let top = CIImage(color: CIColor(red: 1, green: 0.3, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let kept = channels(RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(brightness: 1)), to: top))
        #expect(zip(kept, channels(top)).allSatisfy { abs($0 - $1) < 0.005 }, "a color at the top already is not washed out")
    }

    @Test func whitesClipOrDimTheBrightEndAndKeepBlack() {
        #expect(rendered(0.8, AdjustmentSet(whites: 1)) > 0.99, "light gray becomes white")
        #expect(rendered(1, AdjustmentSet(whites: -1)) < 0.8, "white becomes light gray")
        for amount in [-1.0, 1] {
            #expect(rendered(0, AdjustmentSet(whites: amount)) < 0.01, "black stays black")
            #expect(abs(rendered(0.1, AdjustmentSet(whites: amount)) - color(of: solid(0.1)).r) < 0.01, "the shadows barely move")
        }
    }

    @Test func aGroupSwitchedOffDropsBrightnessAndWhites() {
        var set = AdjustmentSet(brightness: 1, whites: 1)
        set.setEnabled(false, for: .light)
        #expect(RenderPipeline.apply(EditRecipe(adjustments: set), to: gray) === gray)
    }

    @Test func vibranceIncreasesSaturation() {
        let before = color(of: red)
        let after = color(of: RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(vibrance: 1)), to: red))
        #expect(after.r - after.g > before.r - before.g)
    }

    /// Two flat halves: the brighter one is the haze the darker one is seen through.
    private var hazy: CIImage {
        let left = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 50))
        let right = CIImage(color: CIColor(red: 0.7, green: 0.7, blue: 0.7)).cropped(to: CGRect(x: 100, y: 0, width: 100, height: 50))
        return right.composited(over: left).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 50))
    }

    private func sample(_ image: CIImage, _ x: Int, _ y: Int) -> Double {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Double(pixel[0]) / 255
    }

    @Test func dehazeDeepensTheVeiledSideAndKeepsTheAirlight() {
        let output = RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(dehaze: 1)), to: hazy)
        #expect(output.extent == hazy.extent)
        // The darker half carries veil: it drops well below its 0.5. The brighter half is the airlight
        // itself and stays where it was.
        #expect(sample(output, 25, 25) < 0.3)
        #expect(abs(sample(output, 175, 25) - 0.7) < 0.03)
    }

    @Test func negativeDehazeFlattensTheContrast() {
        let output = RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(dehaze: -1)), to: hazy)
        let before = sample(hazy, 175, 25) - sample(hazy, 25, 25)
        let after = sample(output, 175, 25) - sample(output, 25, 25)
        #expect(after > 0)
        #expect(after < before * 0.7)
    }

    @Test func dehazeLeavesAFlatImageAlone() {
        let output = RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(dehaze: 1)), to: gray)
        #expect(abs(color(of: output).r - 0.5) < 0.02)
    }

    @Test func detailAdjustmentsKeepTheExtent() {
        let output = RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(sharpness: -1)), to: gray)
        #expect(output.extent == gray.extent)
        #expect(RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(sharpness: 1)), to: gray).extent == gray.extent)
    }

    /// A 64×48 checkerboard of 4-pixel squares, opaque, drawn with CoreGraphics.
    private func checkerboard() throws -> CIImage {
        let width = 64, height = 48
        let bitmap = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        bitmap.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1))
        for row in 0 ..< height / 4 {
            for column in 0 ..< width / 4 where (row + column).isMultiple(of: 2) {
                bitmap.fill(CGRect(x: column * 4, y: row * 4, width: 4, height: 4))
            }
        }
        return try CIImage(cgImage: #require(bitmap.makeImage()))
    }

    @Test func negativeSharpnessKeepsTheBordersOpaque() throws {
        let image = try checkerboard()
        let softened = RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(sharpness: -1)), to: image)
        var pixels = [UInt8](repeating: 0, count: 64 * 48 * 4)
        context.render(softened, toBitmap: &pixels, rowBytes: 64 * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let borders = (0 ..< 64).flatMap { [($0, 0), ($0, 47)] } + (0 ..< 48).flatMap { [(0, $0), (63, $0)] }
        #expect(borders.allSatisfy { x, y in pixels[(y * 64 + x) * 4 + 3] == 255 })
    }

    @Test func dehazeCachesOnlyItsReducedDarkChannel() throws {
        // The dark channel follows white balance and exposure: one full-size cached intermediate
        // per position of those sliders filled the cache (measured: 1.2 to 5.8 GB over forty).
        let large = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 3000, height: 2000))
        let output = RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(exposure: 0.3, dehaze: 0.6)), to: large)
        let cached = try cachedIntermediateExtents(in: output)
        #expect(!cached.isEmpty)
        #expect(cached.allSatisfy { max($0.width, $0.height) <= Dehaze.analysisLongEdge })
    }

    @Test func curvesLiftMidtonesAndRespectChannels() {
        var set = AdjustmentSet()
        var curves = Curves()
        curves.rgb.insert(CurvePoint(x: 0.5, y: 0.75))
        set.curves = curves
        let before = color(of: gray)
        let lifted = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: gray))
        #expect(lifted.r > before.r + 0.15 && abs(lifted.r - lifted.b) < 0.02)

        var redOnly = Curves()
        redOnly.red.insert(CurvePoint(x: 0.5, y: 0.25))
        set.curves = redOnly
        let tinted = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: gray))
        #expect(tinted.r < before.r - 0.15 && abs(tinted.g - before.g) < 0.02)
    }

    @Test func monochromeRemovesColorAndHonorsTheMix() {
        var set = AdjustmentSet()
        set.monochrome = Monochrome()
        let gray = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: red))
        #expect(abs(gray.r - gray.g) < 0.02 && abs(gray.g - gray.b) < 0.02)
        set.monochrome = Monochrome(red: 1, green: -1, blue: -1)
        let redFiltered = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: red))
        #expect(redFiltered.r > gray.r + 0.1, "a red filter brightens red subjects")
    }

    @Test func monochromeSwitchedOffKeepsTheColors() {
        let set = AdjustmentSet(monochrome: Monochrome(isEnabled: false, red: 1))
        let output = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: red))
        let original = color(of: red)
        #expect(abs(output.r - original.r) < 0.01 && abs(output.g - original.g) < 0.01 && abs(output.b - original.b) < 0.01)
    }

    @Test func aGroupSwitchedOffIsNotApplied() {
        var set = AdjustmentSet(exposure: 1, saturation: -1)
        let original = color(of: red)
        let both = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: red))
        #expect(abs(both.r - both.g) < 0.02 && both.g > original.g + 0.1, "brighter and gray")

        set.setEnabled(false, for: .light)
        let colorOnly = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: red))
        #expect(abs(colorOnly.r - colorOnly.g) < 0.02 && colorOnly.g < both.g - 0.1, "still gray, no longer brighter")

        set.setEnabled(false, for: .color)
        let none = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: red))
        #expect(abs(none.r - original.r) < 0.01 && abs(none.g - original.g) < 0.01 && abs(none.b - original.b) < 0.01)

        set.setEnabled(true, for: .light)
        set.setEnabled(true, for: .color)
        let again = color(of: RenderPipeline.apply(EditRecipe(adjustments: set), to: red))
        #expect(abs(again.r - both.r) < 0.001 && abs(again.g - both.g) < 0.001, "back on, the same render")
    }

    @Test func grainAddsTextureWithoutChangingTheExtent() throws {
        let flat = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        let output = RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(grain: 1)), to: flat)
        #expect(output.extent == flat.extent)
        var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
        context.render(output, toBitmap: &pixels, rowBytes: 64 * 4, bounds: flat.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let reds = stride(from: 0, to: pixels.count, by: 4).map { Double(pixels[$0]) / 255 }
        let mean = reds.reduce(0, +) / Double(reds.count)
        let spread = try #require(reds.max()) - #require(reds.min())
        #expect(spread > 0.05, "grain varies from pixel to pixel")
        #expect(abs(mean - 0.5) < 0.1, "grain keeps the overall brightness")
    }

    @Test func selectiveColorDesaturatesOnlyItsRange() {
        var set = AdjustmentSet()
        var hsl = HSL()
        hsl[.red] = HSLValue(saturation: -1)
        set.hsl = hsl
        let recipe = EditRecipe(adjustments: set)
        let redOut = color(of: RenderPipeline.apply(recipe, to: red))
        #expect(abs(redOut.r - redOut.g) < 0.05, "red is desaturated through the cube")
        let green = CIImage(color: CIColor(red: 0.2, green: 0.8, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let greenOut = color(of: RenderPipeline.apply(recipe, to: green))
        #expect(greenOut.g - greenOut.r > 0.5, "green keeps its saturation")
    }

    @Test func identityCubeIsTransparent() {
        let cube = ColorCube.data(dimension: 9) { ($0, $1, $2) }
        let output = ColorCube.apply(cube, dimension: 9, to: red)
        let before = color(of: red), after = color(of: output)
        #expect(abs(before.r - after.r) < 0.02 && abs(before.g - after.g) < 0.02)
    }

    @Test func factorsAreNeutralAtZero() {
        #expect(RenderPipeline.contrastFactor(0) == 1)
        #expect(RenderPipeline.saturationFactor(0) == 1)
        #expect(RenderPipeline.saturationFactor(-1) == 0)
    }
}

struct HueHistogramTests {
    private func solid(red: CGFloat, green: CGFloat, blue: CGFloat, width: CGFloat = 32) -> CIImage {
        CIImage(color: CIColor(red: red, green: green, blue: blue)).cropped(to: CGRect(x: 0, y: 0, width: width, height: 32))
    }

    @Test func aSolidColorPilesUpAtItsHue() throws {
        let green = try #require(HueHistogramComputer.compute(solid(red: 0, green: 1, blue: 0)))
        #expect(green.bins[120] == 1 && green.bins.filter { $0 > 0 }.count == 1)
        let orange = try #require(HueHistogramComputer.compute(solid(red: 1, green: 0.5, blue: 0)))
        let peak = try #require(orange.bins.firstIndex(of: 1))
        #expect((28 ... 32).contains(peak))
    }

    @Test func graysHaveNoHue() throws {
        let gray = try #require(HueHistogramComputer.compute(solid(red: 0.5, green: 0.5, blue: 0.5)))
        #expect(gray.bins.allSatisfy { $0 == 0 })
        #expect(gray.bars(perRange: 9).allSatisfy { $0.height == 0 })
        #expect(HueHistogramComputer.compute(CIImage.empty()) == nil)
    }

    @Test func faintColorsCountLessAndVividOnesNoMoreThanPlainOnes() {
        // As many pixels of each: vivid red, plain green, faint blue.
        var pixels: [UInt8] = []
        for _ in 0 ..< 100 {
            pixels += [255, 0, 0, 255]
            pixels += [120, 180, 120, 255]
            pixels += [130, 130, 146, 255]
        }
        let histogram = HueHistogramComputer.histogram(ofRGBA: pixels)
        #expect(histogram.bins[0] == 1 && histogram.bins[120] == 1, "a plainly colored area counts as much as a vivid one")
        #expect(histogram.bins[240] == 0.5, "a faint color counts in proportion")
    }

    @Test func barsStandAboveTheRangeOfTheirHue() throws {
        let perRange = 9
        for (index, range) in HSL.ColorRange.allCases.enumerated() {
            var bins = [Float](repeating: 0, count: HueHistogram.binCount)
            bins[Int(range.hue)] = 1
            let bars = HueHistogram(bins: bins).bars(perRange: perRange)
            #expect(bars.count == 8 * perRange)
            let tallest = try #require(bars.indices.max { bars[$0].height < bars[$1].height })
            #expect(tallest / perRange == index, "the hue of \(range) shows in the cell of its swatch")
            #expect(abs(bars[tallest].hue - range.hue) < 8)
        }
    }

    @Test func barsAreAveragesSoWideRangesAreNotFavored() {
        // The same amount of every hue: every bar is as tall, though green's cell spans twice the
        // degrees of red's.
        let bars = HueHistogram(bins: [Float](repeating: 1, count: HueHistogram.binCount)).bars(perRange: 9)
        #expect(bars.allSatisfy { abs($0.height - 1) < 0.0001 })
    }

    @Test func aDominantColorDoesNotFlattenTheRestAndNothingSaturates() throws {
        // A broad hump of oranges and yellows, and a sky of a single blue twenty times as tall.
        var bins = [Float](repeating: 0, count: HueHistogram.binCount)
        for degree in 10 ... 80 {
            bins[degree] = 0.05 * Float(exp(-pow(Double(degree - 45) / 18, 2)))
        }
        for degree in 226 ... 234 {
            bins[degree] = 1
        }
        let bars = HueHistogram(bins: bins).bars(perRange: 12)
        let hump = bars.filter { $0.hue > 10 && $0.hue < 80 }.map(\.height)
        let spike = try #require(bars.filter { $0.hue > 220 && $0.hue < 240 }.map(\.height).max())
        #expect(spike == 1, "the dominant color sets the scale")
        let top = try #require(hump.max())
        #expect(top > 0.3 && top < 0.5, "5 % of the tallest bar is drawn at over a third of the height")
        #expect(hump.filter { $0 > top - 0.01 }.count <= 5, "the hump keeps a rounded top: no plateau")
    }

    @Test func countingTheSampleStaysCheap() {
        var generator = SystemRandomNumberGenerator()
        let pixels = (0 ..< 160 * 160 * 4).map { _ in UInt8.random(in: 0 ... 255, using: &generator) }
        let clock = ContinuousClock()
        var histogram = HueHistogram(bins: [])
        let duration = clock.measure { histogram = HueHistogramComputer.histogram(ofRGBA: pixels) }
        print("Hue histogram of 160x160 pixels: \(duration)")
        #expect(histogram.bins.count == HueHistogram.binCount)
        #expect(duration < .milliseconds(50))
    }
}

struct ColorMixerUpstreamTests {
    @Test func keepsWhatComesBeforeTheMixerAndDropsTheRest() {
        var global = AdjustmentSet(exposure: 1, saturation: 0.3, sharpness: 0.2, grain: 0.5, vignette: Vignette(), monochrome: Monochrome())
        global.hsl = HSL(values: [.red: HSLValue(hue: 0.5)])
        var recipe = EditRecipe(adjustments: global)
        recipe.layers.append(AdjustmentLayer(mask: nil, adjustments: AdjustmentSet(exposure: -1)))
        recipe.geometry = Geometry(angle: 2)

        let upstream = RenderPipeline.colorMixerUpstream(of: recipe, layerIndex: 0)
        #expect(upstream.layers.count == 1 && upstream.geometry == recipe.geometry)
        #expect(upstream.global == AdjustmentSet(exposure: 1, saturation: 0.3, sharpness: 0.2))
    }

    @Test func aLaterLayerSeesTheLayersBeforeIt() {
        var layerSet = AdjustmentSet(contrast: 0.4, grain: 1)
        layerSet.hsl = HSL(values: [.blue: HSLValue(saturation: 1)])
        var recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 1, monochrome: Monochrome()))
        recipe.layers.append(AdjustmentLayer(adjustments: layerSet))

        let upstream = RenderPipeline.colorMixerUpstream(of: recipe, layerIndex: 1)
        #expect(upstream.layers.count == 2)
        #expect(upstream.layers[0] == recipe.layers[0], "the global layer applies in full, its black and white included")
        #expect(upstream.layers[1].adjustments == AdjustmentSet(contrast: 0.4) && upstream.layers[1].mask == nil)
    }

    @Test func theMixerDoesNotChangeItsOwnInput() {
        let red = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        var set = AdjustmentSet(exposure: 0.5)
        let before = RenderPipeline.colorMixerUpstream(of: EditRecipe(adjustments: set), layerIndex: 0)
        set.hsl = HSL(values: [.red: HSLValue(hue: 1, saturation: -1)])
        set.monochrome = Monochrome()
        let after = RenderPipeline.colorMixerUpstream(of: EditRecipe(adjustments: set), layerIndex: 0)
        #expect(before.global == after.global)
        let recipe = EditRecipe(adjustments: set)
        #expect(RenderPipeline.colorMixerUpstream(of: recipe, layerIndex: 0) == RenderPipeline.colorMixerUpstream(of: recipe, layerIndex: 0),
                "the same recipe gives the same upstream recipe, so its histogram is computed once")
        let histogram = HueHistogramComputer.compute(RenderPipeline.apply(after, to: red, geometry: nil))
        #expect(histogram?.bins[0] == 1, "still red, though the photo is shown in black and white")
    }
}

struct HistogramTests {
    @Test func solidGrayPeaksInOneBin() throws {
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        let histogram = try #require(HistogramComputer.compute(gray))
        let peak = try #require(histogram.red.firstIndex(of: 1))
        #expect((120 ... 136).contains(peak), "mid gray lands near the middle bin, got \(peak)")
        #expect(histogram.red.filter { $0 > 0 }.count <= 2)
        #expect(histogram.luminance[peak] == 1)
    }

    @Test func exposureShiftsTheHistogramRight() throws {
        let gray = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let darkHistogram = try #require(HistogramComputer.compute(gray))
        let before = try #require(darkHistogram.red.firstIndex(of: 1))
        let brighter = RenderPipeline.apply(EditRecipe(exposure: 1), to: gray)
        let brightHistogram = try #require(HistogramComputer.compute(brighter))
        let after = try #require(brightHistogram.red.firstIndex(of: 1))
        #expect(after > before)
    }

    @Test func blownOutPixelsPileUpInTheLastBin() throws {
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let blown = RenderPipeline.apply(EditRecipe(exposure: 3), to: gray)
        let histogram = try #require(HistogramComputer.compute(blown))
        #expect(histogram.red.lastIndex(of: 1) == Histogram.binCount - 1)
    }

    @Test func emptyImagesGiveNoHistogram() {
        #expect(HistogramComputer.compute(CIImage.empty()) == nil)
    }
}

struct GeometryRendererTests {
    private let image = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 300, height: 200))

    @Test func cropsInsideTheSafeAreaWithTopLeftOrigin() {
        let geometry = Geometry(crop: UnitRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        let output = GeometryRenderer.apply(geometry, to: image)
        #expect(output.extent == CGRect(x: 0, y: 0, width: 150, height: 100))
    }

    @Test func straighteningShrinksToTheInscribedRectangle() {
        let output = GeometryRenderer.apply(Geometry(angle: 10), to: image)
        let scale = Geometry.inscribedScale(width: 300, height: 200, degrees: 10)
        #expect(abs(output.extent.width - (300 * scale).rounded(.down)) <= 1)
        #expect(abs(output.extent.width / output.extent.height - 1.5) < 0.02, "the aspect ratio is kept")
        #expect(output.extent.origin == .zero)
    }

    @Test func perspectiveKeepsTheFrameItsGeometrySays() {
        let geometry = Geometry(angle: 3, verticalPerspective: -50, horizontalPerspective: 20)
        let output = GeometryRenderer.apply(geometry, to: image)
        let frame = geometry.referenceFrame(width: 300, height: 200)
        #expect(abs(output.extent.width - 300 * frame.scale) <= 2 && abs(output.extent.height - 200 * frame.scale) <= 2)
        #expect(output.extent.origin == .zero)
        // Held at its borders: no transparent pixel comes in along the edges.
        let context = CIContext()
        var pixel = [UInt8](repeating: 0, count: 4)
        for point in [CGPoint(x: 0, y: 0), CGPoint(x: output.extent.width - 1, y: output.extent.height - 1)] {
            context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)), format: .RGBA8, colorSpace: nil)
            #expect(pixel[3] == 255)
        }
    }

    @Test func quarterTurnsSwapTheSides() {
        let output = GeometryRenderer.apply(Geometry(quarterTurns: 1), to: image)
        #expect(output.extent.size == CGSize(width: 200, height: 300))
        #expect(GeometryRenderer.apply(Geometry(quarterTurns: 2), to: image).extent.size == CGSize(width: 300, height: 200))
    }

    @Test func recipeAppliesGeometryBeforeAdjustments() {
        var recipe = EditRecipe(exposure: 1)
        recipe.geometry = Geometry(crop: UnitRect(x: 0, y: 0, width: 0.5, height: 1))
        #expect(RenderPipeline.apply(recipe, to: image).extent.width == 150)
        #expect(RenderPipeline.apply(recipe, to: image, geometry: nil).extent.width == 300)
    }
}

struct MaskRendererTests {
    private let context = CIContext(options: [.useSoftwareRenderer: true])
    private let flat = CIImage(color: CIColor(red: 0.4, green: 0.4, blue: 0.4)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))

    /// Masks are weights, not colors: read them back linearly, without the sRGB encoding.
    private func gray(_ image: CIImage, x: Int, y: Int) -> Double {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB))
        return Double(pixel[0]) / 255
    }

    /// The tint of a mask grows evenly with it on white, highlights beyond white included: mixed
    /// in linear light, half a mask left white nearly white (green at 222 of 255).
    @Test func theTintOfAMaskShowsOnWhite() throws {
        let extent = CGRect(x: 0, y: 0, width: 8, height: 8)
        let linear = try #require(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let gray = try #require(CIColor(red: 0.5, green: 0.5, blue: 0.5, colorSpace: linear))
        let half = CIImage(color: gray).cropped(to: extent)
        for level in [1.0, 3.0] {
            let color = try #require(CIColor(red: level, green: level, blue: level, colorSpace: linear))
            let white = CIImage(color: color).cropped(to: extent)
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(MaskTint.apply(half, to: white), toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 4, y: 4, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            #expect(pixel[0] > 245 && (185 ... 205).contains(pixel[1]), "white at \(level): \(pixel)")
        }
    }

    @Test func aThumbnailShowsTheMaskSmallInTheCroppedFrame() throws {
        let large = CIImage(color: CIColor(red: 0.4, green: 0.4, blue: 0.4)).cropped(to: CGRect(x: 0, y: 0, width: 2000, height: 1000))
        // Selected at the top, fading out between 20 % and 60 % of the height.
        let mask = Mask(.linearGradient(LinearGradientMask()))
        let whole = try #require(MaskThumbnail.render(mask, source: large, geometry: nil))
        #expect(whole.width == 192 && whole.height == 96)
        // The bottom half alone: what is left of the fade, then nothing.
        var geometry = Geometry()
        geometry.crop = UnitRect(x: 0, y: 0.5, width: 1, height: 0.5)
        let cropped = try #require(MaskThumbnail.render(mask, source: large, geometry: geometry))
        #expect(cropped.width == 192 && cropped.height == 48)
        func level(_ image: CGImage, row: Int) throws -> UInt8 {
            let data = try #require(image.dataProvider?.data as Data?)
            return data[row * image.bytesPerRow + (image.width / 2) * 4]
        }
        #expect(try level(whole, row: 2) > 240 && level(whole, row: 90) < 10)
        #expect(try level(cropped, row: 45) < 10 && (20 ... 120).contains(level(cropped, row: 1)))

        var off = mask
        off.components[0].isEnabled = false
        #expect(MaskThumbnail.render(off, source: large, geometry: nil) == nil)
    }

    @Test func linearGradientSelectsOneSide() throws {
        // Selected at the top (unit y 0.2), fading out toward the bottom (unit y 0.6).
        let mask = try #require(MaskRenderer.render(Mask(.linearGradient(LinearGradientMask())), reference: flat))
        #expect(gray(mask, x: 100, y: 95) > 0.95, "top of the image, Core Image y up")
        #expect(gray(mask, x: 100, y: 5) < 0.05, "bottom of the image")
    }

    @Test func radialGradientIsBrightAtItsCenterAndDarkOutside() throws {
        let radial = RadialGradientMask(center: UnitPoint2D(x: 0.25, y: 0.5), radiusX: 0.15, radiusY: 0.3, angle: 0, softness: 0.5)
        let mask = try #require(MaskRenderer.render(Mask(.radialGradient(radial)), reference: flat))
        #expect(gray(mask, x: 50, y: 50) > 0.95)
        #expect(gray(mask, x: 190, y: 50) < 0.05)
    }

    @Test func luminosityAndColorRangesPickTheirTones() throws {
        let half = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
            .composited(over: CIImage(color: CIColor(red: 0.9, green: 0.9, blue: 0.9)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100)))
        let darks = try #require(MaskRenderer.render(Mask(.luminosity(LuminosityRange(low: 0, high: 0.3, softness: 0.05))), reference: half))
        #expect(gray(darks, x: 50, y: 50) > 0.9 && gray(darks, x: 150, y: 50) < 0.1)

        let redAndBlue = CIImage(color: CIColor(red: 0.9, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
            .composited(over: CIImage(color: CIColor(red: 0.1, green: 0.2, blue: 0.9)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100)))
        let blues = try #require(MaskRenderer.render(Mask(.color(ColorRange(hue: 230, hueRange: 30))), reference: redAndBlue))
        #expect(gray(blues, x: 150, y: 50) > 0.9 && gray(blues, x: 50, y: 50) < 0.1)
    }

    @Test func operationsFeatherInvertAndDensity() throws {
        var mask = Mask(.linearGradient(LinearGradientMask(start: UnitPoint2D(x: 0.5, y: 0.1), end: UnitPoint2D(x: 0.5, y: 0.2))))
        mask.components.append(MaskComponent(operation: .subtract, kind: .luminosity(LuminosityRange(low: 0, high: 1, softness: 0))))
        let subtracted = try #require(MaskRenderer.render(mask, reference: flat))
        #expect(gray(subtracted, x: 100, y: 95) < 0.05, "subtracting everything leaves nothing")

        mask.components[1].isEnabled = false
        let switchedOff = try #require(MaskRenderer.render(mask, reference: flat))
        #expect(gray(switchedOff, x: 100, y: 95) > 0.95, "a component switched off is left out")
        mask.components[0].isEnabled = false
        #expect(mask.isEmpty && MaskRenderer.render(mask, reference: flat) == nil, "nothing on selects nothing")
        mask.components[0].isEnabled = true

        mask.components.removeLast()
        mask.isInverted = true
        let inverted = try #require(MaskRenderer.render(mask, reference: flat))
        #expect(gray(inverted, x: 100, y: 95) < 0.05 && gray(inverted, x: 100, y: 5) > 0.95)

        mask.isInverted = false
        mask.density = 0.5
        let dim = try #require(MaskRenderer.render(mask, reference: flat))
        #expect(abs(gray(dim, x: 100, y: 95) - 0.5) < 0.1)

        mask.density = 1
        let hard = try #require(MaskRenderer.render(mask, reference: flat))
        mask.feather = 0.5
        let soft = try #require(MaskRenderer.render(mask, reference: flat))
        // The gradient ends at unit y 0.2 (pixel row 80, Core Image y up); a few rows below, only the
        // feathered mask still has something.
        #expect(gray(hard, x: 100, y: 74) < 0.02)
        #expect(gray(soft, x: 100, y: 74) > 0.03 && gray(soft, x: 100, y: 74) < 0.9, "feathering spreads the edge")
    }

    @Test func brushStrokesPaintAndErase() throws {
        var brush = BrushMask()
        brush.strokes.append(BrushMask.Stroke(points: [UnitPoint2D(x: 0.1, y: 0.5), UnitPoint2D(x: 0.4, y: 0.5)], radius: 0.05, hardness: 1))
        let painted = try #require(MaskRenderer.render(Mask(.brush(brush)), reference: flat))
        #expect(gray(painted, x: 50, y: 50) > 0.9, "on the stroke")
        #expect(gray(painted, x: 150, y: 50) < 0.05, "away from it")
        #expect(gray(painted, x: 50, y: 5) < 0.05, "outside the brush radius")

        brush.strokes.append(BrushMask.Stroke(points: [UnitPoint2D(x: 0.25, y: 0.5)], radius: 0.03, hardness: 1, erases: true))
        let erased = try #require(MaskRenderer.render(Mask(.brush(brush)), reference: flat))
        #expect(gray(erased, x: 50, y: 50) < 0.05, "the eraser clears the middle of the stroke")
        #expect(gray(erased, x: 25, y: 50) > 0.9, "the rest of the stroke stays")

        let soft = BrushMask(strokes: [BrushMask.Stroke(points: [UnitPoint2D(x: 0.5, y: 0.5)], radius: 0.1, hardness: 0)])
        let softMask = try #require(MaskRenderer.render(Mask(.brush(soft)), reference: flat))
        #expect(gray(softMask, x: 100, y: 50) > 0.6 && gray(softMask, x: 118, y: 50) < gray(softMask, x: 100, y: 50), "a soft brush fades outward")
    }

    /// Drawn on the original, gradients and strokes go where the geometry takes what was under them.
    @Test func drawnMasksFollowThePhotoThroughItsGeometry() throws {
        let spot = UnitPoint2D(x: 0.2, y: 0.3)
        let radial = Mask(.radialGradient(RadialGradientMask(center: spot, radiusX: 0.05, radiusY: 0.05, softness: 0.2)))
        let brush = Mask(.brush(BrushMask(strokes: [BrushMask.Stroke(points: [spot], radius: 0.05, hardness: 1)])))
        for geometry in [Geometry(isFlippedHorizontally: true), Geometry(quarterTurns: 1), Geometry(angle: 8),
                         Geometry(verticalPerspective: -60), Geometry(angle: 5, quarterTurns: 3, isFlippedHorizontally: true, verticalPerspective: 35, horizontalPerspective: -50)]
        {
            let reference = GeometryRenderer.straighten(flat, with: geometry)
            let mapped = geometry.referencePoint(fromSource: spot, width: 200, height: 100)
            let x = Int(mapped.x * reference.extent.width), y = Int((1 - mapped.y) * reference.extent.height)
            for mask in [radial, brush] {
                let image = try #require(MaskRenderer.render(mask, reference: reference, original: flat.extent, geometry: geometry))
                #expect(image.extent == reference.extent)
                #expect(gray(image, x: x, y: y) > 0.9, "selected where the spot went, for \(geometry)")
            }
        }
        // Flipped, the spot moved to the other side: nothing is selected where it was.
        let flipped = Geometry(isFlippedHorizontally: true)
        let image = try #require(MaskRenderer.render(radial, reference: GeometryRenderer.straighten(flat, with: flipped), original: flat.extent, geometry: flipped))
        #expect(gray(image, x: 40, y: 70) < 0.05 && gray(image, x: 160, y: 70) > 0.9)
    }

    @Test func maskedLayerChangesOnlyItsRegionAndSurvivesCropping() {
        var recipe = EditRecipe()
        var layer = AdjustmentLayer(mask: Mask(.linearGradient(LinearGradientMask(start: UnitPoint2D(x: 0.5, y: 0.3), end: UnitPoint2D(x: 0.5, y: 0.31)))))
        layer.adjustments.exposure = 2
        recipe.layers.append(layer)
        let output = RenderPipeline.apply(recipe, to: flat)
        #expect(gray(output, x: 100, y: 90) > gray(flat, x: 100, y: 90) * 2, "top rows are brightened (+2 EV)")
        #expect(abs(gray(output, x: 100, y: 10) - gray(flat, x: 100, y: 10)) < 0.02, "bottom rows are untouched")

        // Cropping to the bottom half afterwards must not drag the mask along.
        recipe.geometry = Geometry(crop: UnitRect(x: 0, y: 0.5, width: 1, height: 0.5))
        let cropped = RenderPipeline.apply(recipe, to: flat)
        #expect(cropped.extent.height == 50)
        #expect(abs(gray(cropped, x: 100, y: 45) - gray(flat, x: 100, y: 10)) < 0.02, "the kept half was never under the mask")
    }
}
