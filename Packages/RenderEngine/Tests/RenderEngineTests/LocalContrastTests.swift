import CoreImage
import CoreImage.CIFilterBuiltins
import EditModel
import Metal
@testable import RenderEngine
import Testing

struct LocalContrastTests {
    private let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private let frame = CGRect(x: 0, y: 0, width: 256, height: 256)

    /// One row of the image's red channel, in linear light.
    private func row(_ image: CIImage, y: Int = 128) -> [Double] {
        let width = Int(frame.width)
        var pixels = [Float](repeating: 0, count: width * 4)
        context.render(image, toBitmap: &pixels, rowBytes: width * 16, bounds: CGRect(x: 0, y: y, width: width, height: 1),
                       format: .RGBAf, colorSpace: linear)
        return stride(from: 0, to: pixels.count, by: 4).map { Double(pixels[$0]) }
    }

    private func flat(_ value: Double) -> CIImage {
        CIImage(color: CIColor(red: value, green: value, blue: value, colorSpace: linear)!).cropped(to: frame)
    }

    /// Vertical stripes `period` pixels wide each, between two linear grays, with soft edges.
    private func stripes(period: Double, dark: Double, light: Double, sharpness: Double = 0, in frame: CGRect? = nil) -> CIImage {
        let frame = frame ?? self.frame
        let generator = CIFilter.stripesGenerator()
        generator.width = Float(period)
        generator.sharpness = Float(sharpness)
        generator.color0 = CIColor(red: dark, green: dark, blue: dark, colorSpace: linear)!
        generator.color1 = CIColor(red: light, green: light, blue: light, colorSpace: linear)!
        return generator.outputImage!.cropped(to: frame)
    }

    /// Gap between the brightest and the darkest pixel of a row, away from the image's borders.
    private func contrast(_ image: CIImage) -> Double {
        let values = row(image)[64 ..< 192]
        return values.max()! - values.min()!
    }

    private func render(_ image: CIImage, texture: Double = 0, clarity: Double = 0) -> CIImage {
        RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(texture: texture, clarity: clarity)), to: image)
    }

    private func render(_ image: CIImage, selective: SelectiveClarity) -> CIImage {
        RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(selectiveClarity: selective)), to: image)
    }

    /// The same amounts in the three tonal ranges.
    private func everywhere(texture: Double = 0, clarity: Double = 0) -> SelectiveClarity {
        let amounts = SelectiveClarity.Amounts(texture: texture, clarity: clarity)
        return SelectiveClarity(shadows: amounts, midtones: amounts, highlights: amounts)
    }

    @Test func luminanceIsReadInStopsFromMiddleGray() {
        #expect(abs(LocalContrast.encodedStops(ofLuminance: 0.18) - 10.0 / 14) < 1e-9)
        #expect(abs(LocalContrast.encodedStops(ofLuminance: 0.36) - 11.0 / 14) < 1e-9)
        #expect(LocalContrast.encodedStops(ofLuminance: 0) == 0)
        #expect(LocalContrast.encodedStops(ofLuminance: 100) == 1)
        // What the filters compute is the same, through the cube root and the table.
        for luminance in [0.002, 0.045, 0.18, 0.5, 1, 2] {
            let encoded = row(LocalContrast.encodedStops(of: flat(luminance)))[10]
            #expect(abs(encoded - LocalContrast.encodedStops(ofLuminance: luminance)) < 0.002, "luminance \(luminance)")
        }
    }

    @Test func theShapesFollowTheDetailAndTameStrongEdges() {
        #expect(LocalContrast.textureShape(0) == 0 && LocalContrast.clarityShape(0) == 0)
        #expect(abs(LocalContrast.textureShape(0.2) - 0.2) < 1e-9, "fine detail is taken as is")
        #expect(LocalContrast.textureShape(-0.2) == -LocalContrast.textureShape(0.2))
        #expect(abs(LocalContrast.textureShape(3) - 0.4) < 1e-9, "a strong edge gets less than a faint one's share")
        #expect(LocalContrast.clarityShape(4) == LocalContrast.clarityLimit)
        #expect(LocalContrast.midtoneWeight(stops: 0) == 1)
        #expect(abs(LocalContrast.midtoneWeight(stops: -9) - LocalContrast.clarityOutsideMidtones) < 0.001)
    }

    @Test(arguments: [0.02, 0.18, 0.7, 1.5])
    func aFlatImageIsLeftAlone(value: Double) {
        for (texture, clarity) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1), (0.6, -0.4)] {
            let output = render(flat(value), texture: texture, clarity: clarity)
            #expect(output.extent == frame)
            // Within 3 %: the smoothed copies are held in half floats, whose steps are 0.007 stop
            // apart here and which the software renderer of the tests rounds down (under 1 % on a GPU).
            let rendered = row(output)
            #expect(abs(rendered[128] - value) < value * 0.03, "texture \(texture), clarity \(clarity)")
            #expect(abs(rendered[0] - value) < value * 0.03, "the border too")
        }
    }

    @Test func textureSetsTheContrastOfFineDetail() {
        let fine = stripes(period: 2, dark: 0.16, light: 0.2, sharpness: 1)
        let before = contrast(fine)
        #expect(contrast(render(fine, texture: 1)) > before * 1.3)
        #expect(contrast(render(fine, texture: 0.5)) < contrast(render(fine, texture: 1)))
        #expect(contrast(render(fine, texture: -1)) < before * 0.8)
    }

    @Test func textureLeavesLargeShapesAlone() {
        let wide = stripes(period: 64, dark: 0.1, light: 0.3)
        let before = row(wide), after = row(render(wide, texture: 1))
        // In the middle of a stripe, far from its edges.
        #expect(abs(after[96] - before[96]) < before[96] * 0.02)
        #expect(abs(after[160] - before[160]) < before[160] * 0.02)
    }

    @Test func claritySetsTheContrastOfLargerShapes() {
        // Soft waves a few pixels wide, half a stop apart: too gentle to be edges the base keeps.
        let waves = stripes(period: 6, dark: 0.15, light: 0.21)
        let before = contrast(waves)
        #expect(contrast(render(waves, clarity: 1)) > before * 1.2)
        #expect(contrast(render(waves, clarity: -1)) < before * 0.85)
    }

    @Test func clarityKeepsItsHaloShortAlongAStrongEdge() {
        // Four stops between the two halves. A plain blur as the base would read the pixels next to
        // the edge as two stops of detail and more than double the bright side; the edge-aware base
        // follows most of the edge.
        let edge = flat(0.8).cropped(to: CGRect(x: 128, y: 0, width: 128, height: 256)).composited(over: flat(0.05))
        let before = row(edge), after = row(render(edge, clarity: 1))
        for x in [126, 130] {
            #expect(abs(after[x] - before[x]) < before[x] * 0.4, "next to the edge, at \(x)")
        }
        for x in [90, 108, 148, 166] {
            #expect(abs(after[x] - before[x]) < before[x] * 0.03, "away from the edge, at \(x)")
        }
    }

    @Test func colorsKeepTheirHue() throws {
        let color = try CIImage(color: #require(CIColor(red: 0.4, green: 0.2, blue: 0.1, colorSpace: linear))).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 256))
        let striped = color.composited(over: stripes(period: 2, dark: 0.16, light: 0.2, sharpness: 1))
        var pixel = [Float](repeating: 0, count: 4)
        context.render(render(striped, texture: 1), toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 3, y: 128, width: 1, height: 1),
                       format: .RGBAf, colorSpace: linear)
        #expect(abs(Double(pixel[0] / pixel[1]) - 2) < 0.02 && abs(Double(pixel[1] / pixel[2]) - 2) < 0.02, "one gain for the three channels")
        #expect(pixel[3] == 1)
    }

    @Test func aGroupSwitchedOffDropsThem() {
        var set = AdjustmentSet(texture: 1, clarity: 1)
        set.setEnabled(false, for: .effects)
        let image = flat(0.18)
        #expect(RenderPipeline.apply(EditRecipe(adjustments: set), to: image) === image)
    }

    // MARK: Selective clarity

    @Test func theTonalRangesShareEveryTone() {
        for stops in stride(from: -10.0, through: 4, by: 0.25) {
            let weights = LocalContrast.rangeWeights(stops: stops)
            #expect(abs(weights.shadows + weights.midtones + weights.highlights - 1) < 1e-12, "at \(stops) stops")
            #expect(weights.shadows >= 0 && weights.midtones >= 0 && weights.highlights >= 0, "at \(stops) stops")
        }
        #expect(LocalContrast.rangeWeights(stops: -4) == (1, 0, 0), "deep shadows")
        #expect(LocalContrast.rangeWeights(stops: 0) == (0, 1, 0), "middle gray")
        #expect(LocalContrast.rangeWeights(stops: 2.4) == (0, 0, 1), "next to white")
        // Halfway through each fade, near 30 % and 70 % on a display.
        #expect(abs(LocalContrast.rangeWeights(stops: -1.3).shadows - 0.5) < 1e-9 && abs(LocalContrast.rangeWeights(stops: 1.3).highlights - 0.5) < 1e-9)
    }

    @Test(arguments: [0.004, 0.02, 0.18, 0.7, 1.5])
    func selectiveClarityLeavesAFlatImageAlone(value: Double) {
        for selective in [everywhere(texture: 1), everywhere(clarity: -1),
                          SelectiveClarity(shadows: .init(texture: 1, clarity: -1), highlights: .init(texture: -1, clarity: 1))]
        {
            let output = render(flat(value), selective: selective)
            #expect(output.extent == frame)
            let rendered = row(output)
            #expect(abs(rendered[128] - value) < value * 0.03, "\(selective)")
            #expect(abs(rendered[0] - value) < value * 0.03, "the border too")
        }
    }

    @Test(arguments: [0.5, -0.8])
    func theSameAmountInEveryRangeIsTheTextureSlider(amount: Double) {
        // The shares of the three ranges add up to 1, so this is the slider of the whole photo,
        // whatever the tones: stripes in the shadows, around middle gray and in the highlights.
        for (dark, light) in [(0.008, 0.01), (0.16, 0.2), (0.7, 0.85)] {
            let fine = stripes(period: 2, dark: dark, light: light, sharpness: 1)
            let whole = row(render(fine, texture: amount)), ranged = row(render(fine, selective: everywhere(texture: amount)))
            for x in 64 ..< 192 {
                #expect(abs(ranged[x] - whole[x]) < whole[x] * 0.02, "stripes from \(dark), at \(x)")
            }
        }
    }

    @Test func textureOfATonalRangeLeavesTheOtherRangesAlone() {
        let ranges: [(SelectiveClarity.TonalRange, dark: Double, light: Double)] = [(.shadows, 0.008, 0.01), (.midtones, 0.16, 0.2), (.highlights, 0.8, 1)]
        for (range, dark, light) in ranges {
            let fine = stripes(period: 2, dark: dark, light: light, sharpness: 1)
            let before = contrast(fine)
            for other in SelectiveClarity.TonalRange.allCases {
                var selective = SelectiveClarity()
                selective[other].texture = 1
                let after = contrast(render(fine, selective: selective))
                if other == range {
                    #expect(after > before * 1.3, "\(other) texture on \(range)")
                    selective[other].texture = -1
                    #expect(contrast(render(fine, selective: selective)) < before * 0.8, "negative \(other) texture on \(range)")
                } else {
                    #expect(abs(after - before) < before * 0.03, "\(other) texture on \(range)")
                }
            }
        }
    }

    @Test func clarityOfATonalRangeLeavesTheOtherRangesAlone() {
        // The soft waves of `claritySetsTheContrastOfLargerShapes`, in each range.
        let ranges: [(SelectiveClarity.TonalRange, dark: Double, light: Double)] = [(.shadows, 0.0075, 0.0105), (.midtones, 0.15, 0.21), (.highlights, 0.75, 1.05)]
        for (range, dark, light) in ranges {
            let waves = stripes(period: 6, dark: dark, light: light)
            let before = contrast(waves)
            for other in SelectiveClarity.TonalRange.allCases {
                var selective = SelectiveClarity()
                selective[other].clarity = 1
                let after = contrast(render(waves, selective: selective))
                if other == range {
                    #expect(after > before * 1.2, "\(other) clarity on \(range)")
                    selective[other].clarity = -1
                    #expect(contrast(render(waves, selective: selective)) < before * 0.85, "negative \(other) clarity on \(range)")
                } else {
                    #expect(abs(after - before) < before * 0.03, "\(other) clarity on \(range)")
                }
            }
        }
    }

    @Test func oppositeAmountsMeetBetweenTwoRanges() {
        // Stripes around -1.3 stops, where the shadows and the midtones each have half: as much
        // texture added by the ones as taken by the others leaves them as they are.
        let level = 0.18 * exp2(-1.3)
        let fine = stripes(period: 2, dark: level * 0.9, light: level * 1.1, sharpness: 1)
        let before = contrast(fine)
        // A negative texture keeps a share of its strength: the positive one is set to match.
        let selective = SelectiveClarity(shadows: .init(texture: LocalContrast.negativeTextureShare), midtones: .init(texture: -1))
        #expect(abs(contrast(render(fine, selective: selective)) - before) < before * 0.05)
        #expect(contrast(render(fine, selective: SelectiveClarity(shadows: .init(texture: LocalContrast.negativeTextureShare)))) > before * 1.1)
    }

    @Test func selectiveClarityAddsToTheSlidersOfTheWholePhoto() {
        let fine = stripes(period: 2, dark: 0.16, light: 0.2, sharpness: 1)
        let slider = contrast(render(fine, texture: 0.5))
        let both = contrast(RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(texture: 0.5, selectiveClarity: everywhere(texture: 0.5))), to: fine))
        #expect(both > slider * 1.1)
        // Two halves in stops are the whole slider.
        #expect(abs(both - contrast(render(fine, texture: 1))) < both * 0.03)
    }

    /// A photo wide enough for the tones to be read on a reduced copy, dark on its left half and
    /// bright on its right one: each half answers to its own range. Made of pixels, as a photo is.
    @Test func theTonalRangeIsReadAroundEachPixel() throws {
        let wide = CGRect(x: 0, y: 0, width: 2048, height: 64)
        #expect(LocalContrast.reduction(forSigma: LocalContrast.claritySigmaFraction * wide.width, pixelsKept: 3) > 1)
        let bright = stripes(period: 2, dark: 0.8, light: 1, sharpness: 1, in: CGRect(x: 1024, y: 0, width: 1024, height: 64))
        let drawn = bright.composited(over: stripes(period: 2, dark: 0.008, light: 0.01, sharpness: 1, in: wide))
        let photo = try CIImage(cgImage: #require(context.createCGImage(drawn, from: wide, format: .RGBAh, colorSpace: linear)))
        // Contrast of the fine stripes in the middle of each half.
        func contrasts(_ image: CIImage) -> (dark: Double, bright: Double) {
            var pixels = [Float](repeating: 0, count: 2048 * 4)
            context.render(image, toBitmap: &pixels, rowBytes: 2048 * 16, bounds: CGRect(x: 0, y: 32, width: 2048, height: 1), format: .RGBAf, colorSpace: linear)
            let values = stride(from: 0, to: pixels.count, by: 4).map { Double(pixels[$0]) }
            return (values[256 ..< 768].max()! - values[256 ..< 768].min()!, values[1280 ..< 1792].max()! - values[1280 ..< 1792].min()!)
        }
        let before = contrasts(photo)
        let shadows = contrasts(render(photo, selective: SelectiveClarity(shadows: .init(texture: 1))))
        #expect(shadows.dark > before.dark * 1.3 && abs(shadows.bright - before.bright) < before.bright * 0.03)
        let highlights = contrasts(render(photo, selective: SelectiveClarity(highlights: .init(texture: 1))))
        #expect(highlights.bright > before.bright * 1.3 && abs(highlights.dark - before.dark) < before.dark * 0.03)
        let midtones = contrasts(render(photo, selective: SelectiveClarity(midtones: .init(texture: 1, clarity: 1))))
        #expect(abs(midtones.dark - before.dark) < before.dark * 0.03 && abs(midtones.bright - before.bright) < before.bright * 0.03)
    }

    @Test func selectiveClaritySwitchedOffIsDropped() {
        var set = AdjustmentSet(selectiveClarity: everywhere(texture: 1, clarity: 1))
        let image = flat(0.18)
        #expect(RenderPipeline.apply(EditRecipe(adjustments: set), to: image) !== image)
        set.setEnabled(false, for: .selectiveClarity)
        #expect(RenderPipeline.apply(EditRecipe(adjustments: set), to: image) === image)
    }

    /// On the canvas, as the editor draws it: a photo whose texture is worked out on a copy half
    /// its size (2800 to 5500 pixels along its long edge) showed a band a fifth lighter along its
    /// borders. It takes grain to show, a flat color having no detail to raise, and a view the
    /// photo doesn't fit by a round factor: Core Image then merges the two scales into one that
    /// reads beyond the image.
    @MainActor @Test func textureLeavesNoBandAlongTheBorders() throws {
        let renderer = try #require(CanvasRenderer())
        let width = 1720, height = 1147
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .shared
        let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))
        let queue = try #require(renderer.device.makeCommandQueue())
        // Mean green of each of the twelve leftmost columns, as drawn.
        func columns(_ image: CIImage) throws -> [Double] {
            let commandBuffer = try #require(queue.makeCommandBuffer())
            #expect(renderer.render(image, into: texture, commandBuffer: commandBuffer, pointScale: 1))
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            return (0 ..< 12).map { x in (50 ..< height - 50).reduce(0.0) { $0 + Double(bytes[($1 * width + x) * 4 + 1]) } / Double(height - 100) }
        }
        let extent = CGRect(x: 0, y: 0, width: 3120, height: 2080)
        #expect(LocalContrast.reduction(forSigma: LocalContrast.textureSigmaFraction * extent.width, pixelsKept: 2.5) == 2)
        let level = CIVector(x: 0.2, y: 0, z: 0, w: 0)
        let grainy = try #require(CIFilter(name: "CIRandomGenerator")?.outputImage).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": level, "inputGVector": level, "inputBVector": level,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0.2, y: 0.2, z: 0.2, w: 1),
        ]).cropped(to: extent)
        let plain = try columns(grainy)
        let textured = try columns(RenderPipeline.apply(EditRecipe(adjustments: AdjustmentSet(texture: 1)), to: grainy))
        let gains = zip(plain, textured).map { $1 / $0 }
        // The border gains what the columns further in do.
        #expect(gains.allSatisfy { abs($0 / gains[11] - 1) < 0.05 }, "gains from the border in: \(gains.map { ($0 * 100).rounded() / 100 })")
    }
}
