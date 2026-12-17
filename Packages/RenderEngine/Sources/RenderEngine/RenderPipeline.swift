import CoreImage
import CoreImage.CIFilterBuiltins
import EditModel

/// Turns an `EditRecipe` into a Core Image filter chain. Pure function of its inputs.
///
/// The image it is given is the original already decoded with the recipe's noise reduction
/// (`SourceImage.image(denoise:)`): that one setting belongs to the decoding, not to the chain.
/// Retouches come first, on that image, then the geometry, then the layers in order; within a layer
/// the adjustments run in the engine's fixed order: white balance, exposure, dehaze, highlights and
/// shadows, texture and clarity (the photo's and those of its tonal ranges, as one), brightness and
/// whites, black point, contrast, curves, color, selective color, detail, black and white, the LUT,
/// then effects.
///
/// The image may be a reduced copy of the photo (`SourceImage.proxy`), `scale` saying how many of
/// its pixels make one of the photo's: the result is then what the photo itself would give, reduced
/// as much. Whatever is sized in pixels of the photo (a radius, a grain) must be multiplied by it;
/// what is sized as a share of the image follows by itself.
public nonisolated enum RenderPipeline {
    public static func apply(_ recipe: EditRecipe, to image: CIImage) -> CIImage {
        apply(recipe, to: image, geometry: recipe.geometry)
    }

    /// Full render: retouches, straighten, global layer, masked layers blended through their masks,
    /// then crop. `geometry` can be overridden (the crop tool shows the straightened image without
    /// its crop); `masks` holds the precomputed images of model-based mask components, by component
    /// id, and `fills` the precomputed fills of the retouches, by retouch id (`RetouchRenderer`).
    /// `luts` is where the tables the recipe names are read from. `scale` is 1 for the photo itself;
    /// the fills, which are in the photo's pixels, are reduced with it. `imageIsStable` says `image`
    /// is the same object from one render to the next (the decoded original or its proxy, not an
    /// image made per position of a noise reduction slider): only then is the retouched image
    /// cached by Core Image.
    public static func apply(_ recipe: EditRecipe, to image: CIImage, geometry: Geometry?, masks: [UUID: CIImage] = [:],
                             fills: [UUID: CIImage] = [:], luts: LUTLibrary = .shared, scale: CGFloat = 1,
                             imageIsStable: Bool = false) -> CIImage
    {
        let placedFills = scale == 1 ? fills : fills.mapValues { $0.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        var current = recipe.retouches.isEmpty
            ? image
            : RetouchRenderer.apply(recipe.retouches, fills: placedFills, to: image, cache: imageIsStable)
        let original = current.extent
        if let geometry {
            current = GeometryRenderer.straighten(current, with: geometry)
        }
        let reference = current
        // What stays once cropped: the vignette is fitted to it, not to the whole reference.
        let frame = geometry.map { GeometryRenderer.cropRect(of: $0, in: reference.extent) }
        for (index, layer) in recipe.layers.enumerated() where layer.isEnabled && !layer.adjustments.isIdentity {
            if index == 0 || layer.mask == nil {
                current = apply(layer.adjustments, to: current, frame: frame, luts: luts, scale: scale)
            } else if let mask = layer.mask, let maskImage = MaskRenderer.render(mask, reference: reference, original: original, geometry: geometry, resolved: masks) {
                let adjusted = apply(layer.adjustments, to: current, frame: frame, luts: luts, scale: scale)
                let blend = CIFilter.blendWithMask()
                blend.inputImage = adjusted
                blend.backgroundImage = current
                blend.maskImage = maskImage
                current = (blend.outputImage ?? current).cropped(to: reference.extent)
            }
        }
        if let geometry {
            current = GeometryRenderer.crop(current, with: geometry)
        }
        return current
    }

    /// The part of a recipe that makes the image a layer's color mixer works on: the layers before
    /// it, then its own adjustments up to the mixer, on the whole image. Rendering it shows the
    /// hues the mixer can act on, whatever comes after (black and white, LUT, grain, vignette, later
    /// layers). Follows the order of `apply(_:to:frame:)`.
    public static func colorMixerUpstream(of recipe: EditRecipe, layerIndex: Int) -> EditRecipe {
        guard recipe.layers.indices.contains(layerIndex) else { return recipe }
        var adjustments = recipe.layers[layerIndex].adjustments
        adjustments.hsl = nil
        adjustments.monochrome = nil
        adjustments.lut = nil
        adjustments.grain = nil
        adjustments.vignette = nil
        var upstream = recipe
        // The same layer, without its mask: equal recipes must give equal upstream recipes.
        let layer = recipe.layers[layerIndex]
        upstream.layers = Array(recipe.layers.prefix(layerIndex)) + [AdjustmentLayer(id: layer.id, isEnabled: layer.isEnabled, adjustments: adjustments)]
        return upstream
    }

    /// The part of a recipe that makes the image a layer's white balance works on: the layers
    /// before it, on the whole image, and nothing of its own, since the white balance comes first
    /// in a layer. What the neutral gray picker reads the photo's colors from.
    public static func whiteBalanceUpstream(of recipe: EditRecipe, layerIndex: Int) -> EditRecipe {
        var upstream = recipe
        upstream.layers = Array(recipe.layers.prefix(max(layerIndex, 0)))
        return upstream
    }

    /// One layer's adjustments. `frame` is the part of the image that will be kept, for the
    /// adjustments that depend on the final frame (the vignette); nil means the whole image.
    public static func apply(_ adjustments: AdjustmentSet, to image: CIImage, frame: CGRect? = nil, luts: LUTLibrary = .shared,
                             scale: CGFloat = 1) -> CIImage
    {
        // Without the groups that are switched off: their values stay in the recipe, unused.
        let adjustments = adjustments.effective
        var output = image

        output = WhiteBalance.apply(temperature: adjustments.temperature ?? 0, tint: adjustments.tint ?? 0, to: output)

        if let ev = adjustments.exposure, ev != 0 {
            let exposure = CIFilter.exposureAdjust()
            exposure.inputImage = output
            exposure.ev = Float(ev)
            output = exposure.outputImage ?? output
        }

        if let dehaze = adjustments.dehaze, dehaze != 0 {
            output = Dehaze.apply(dehaze, to: output)
        }

        let highlights = adjustments.highlights ?? 0
        let shadows = adjustments.shadows ?? 0
        if highlights != 0 || shadows != 0 {
            let tones = CIFilter.highlightShadowAdjust()
            tones.inputImage = output
            // The filter only recovers highlights (1 = untouched, 0.3 = strongest). Lifting them is a
            // gentle tone-curve push on the upper range instead.
            tones.highlightAmount = Float(1 + min(highlights, 0) * 0.7)
            tones.shadowAmount = Float(shadows)
            tones.radius = Float(Self.toneRadius * scale)
            output = tones.outputImage ?? output
            if highlights > 0 {
                let curve = CIFilter.toneCurve()
                curve.inputImage = output
                curve.point0 = CGPoint(x: 0, y: 0)
                curve.point1 = CGPoint(x: 0.25, y: 0.25)
                curve.point2 = CGPoint(x: 0.5, y: 0.5)
                curve.point3 = CGPoint(x: 0.75, y: 0.75 + highlights * 0.12)
                curve.point4 = CGPoint(x: 1, y: 1)
                output = curve.outputImage ?? output
            }
        }

        // On the tones as exposed and recovered, before the curves that shape them for display: the
        // detail is measured in stops, which a tone curve would bend.
        let texture = adjustments.texture ?? 0
        let clarity = adjustments.clarity ?? 0
        let selective = adjustments.selectiveClarity.flatMap { $0.isNeutral ? nil : $0 }
        if texture != 0 || clarity != 0 || selective != nil {
            output = LocalContrast.apply(texture: texture, clarity: clarity, selective: selective, to: output)
        }

        // Before the black point and the contrast, which then act on the ends of the tones as
        // brightness and whites left them.
        let brightness = adjustments.brightness ?? 0
        let whites = adjustments.whites ?? 0
        if brightness != 0 || whites != 0 {
            output = BrightnessAndWhites.apply(brightness: brightness, whites: whites, to: output)
        }

        if let blackPoint = adjustments.blackPoint, blackPoint != 0 {
            // A tone curve anchored at the black end: negative values push the darkest input to black,
            // positive values raise what black maps to. The rest of the curve stays on the diagonal.
            let curve = CIFilter.toneCurve()
            curve.inputImage = output
            curve.point0 = blackPoint < 0 ? CGPoint(x: -blackPoint * Self.blackPointSpan, y: 0) : CGPoint(x: 0, y: blackPoint * Self.blackPointSpan)
            curve.point1 = CGPoint(x: 0.25, y: 0.25)
            curve.point2 = CGPoint(x: 0.5, y: 0.5)
            curve.point3 = CGPoint(x: 0.75, y: 0.75)
            curve.point4 = CGPoint(x: 1, y: 1)
            output = curve.outputImage ?? output
        }

        let contrast = adjustments.contrast ?? 0
        let saturation = adjustments.saturation ?? 0
        if contrast != 0 || saturation != 0 {
            let controls = CIFilter.colorControls()
            controls.inputImage = output
            controls.contrast = contrastFactor(contrast)
            controls.saturation = saturationFactor(saturation)
            controls.brightness = 0
            output = controls.outputImage ?? output
        }

        if let curves = adjustments.curves, !curves.isIdentity {
            output = applyCurves(curves, to: output)
        }

        if let vibrance = adjustments.vibrance, vibrance != 0 {
            let filter = CIFilter.vibrance()
            filter.inputImage = output
            filter.amount = Float(vibrance)
            output = filter.outputImage ?? output
        }

        if let sharpness = adjustments.sharpness, sharpness != 0 {
            if sharpness > 0 {
                let filter = CIFilter.unsharpMask()
                filter.inputImage = output
                filter.radius = Float(Self.sharpenRadius * scale)
                filter.intensity = Float(sharpness * 1.5)
                output = filter.outputImage ?? output
            } else {
                let blur = CIFilter.gaussianBlur()
                // Held at its borders, or they blur into the transparency around the image and
                // come out as a dark, semi-transparent rim.
                blur.inputImage = output.clampedToExtent()
                blur.radius = Float(-sharpness * Self.softenRadius * scale)
                // The blur of a clamped image is infinite; keep the image's own frame.
                output = (blur.outputImage ?? output).cropped(to: output.extent)
            }
        }

        if let hsl = adjustments.hsl, !hsl.isIdentity {
            output = ColorCube.apply(ColorCube.data(for: hsl), to: output)
        }

        if let monochrome = adjustments.monochrome, monochrome.isEnabled {
            let weights = monochrome.weights
            let mix = CIVector(x: weights.red, y: weights.green, z: weights.blue, w: 0)
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = output
            matrix.rVector = mix
            matrix.gVector = mix
            matrix.bVector = mix
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            output = matrix.outputImage ?? output
        }

        // A table the library no longer has leaves the photo as it is.
        if let lut = adjustments.lut, !lut.isNeutral, let name = lut.name, let table = luts.table(named: name) {
            output = applyLUT(table, intensity: lut.intensity, to: output)
        }

        if let grain = adjustments.grain, grain > 0 {
            output = applyGrain(grain, to: output, scale: scale)
        }

        if let vignette = adjustments.vignette, !vignette.isNeutral {
            output = VignetteRenderer.apply(vignette, to: output, frame: frame ?? output.extent)
        }
        return output
    }

    /// A look from the LUT library, read in sRGB display values as LUTs for photos are made, then
    /// mixed with the image it was applied to. The mix is done by the GPU: a table refitted for
    /// each intensity would cost a million floats per slider move.
    static func applyLUT(_ table: LUTLibrary.Table, intensity: Double, to image: CIImage) -> CIImage {
        let graded = ColorCube.apply(table.data, dimension: table.dimension, to: image)
        guard intensity < 1 else { return graded }
        let mix = CIFilter.mix()
        mix.inputImage = graded
        mix.backgroundImage = image
        mix.amount = Float(intensity)
        return mix.outputImage ?? graded
    }

    /// Film-like grain: position-based noise (so preview and export match), reduced to gray, centered on
    /// mid-gray with a strength set by the slider, then overlaid on the image.
    static func applyGrain(_ amount: Double, to image: CIImage, scale: CGFloat = 1) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite else { return image }
        let strength = amount * 0.35
        let gray = CIVector(x: 0.33, y: 0.33, z: 0.34, w: 0)
        let noise = CIFilter.randomGenerator().outputImage?
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": gray, "inputGVector": gray, "inputBVector": gray,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            // Scale the noise around 0.5: 0.5 + (n - 0.5) * strength.
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0),
                "inputBiasVector": CIVector(x: 0.5 * (1 - strength), y: 0.5 * (1 - strength), z: 0.5 * (1 - strength), w: 0),
            ])
            .transformed(by: CGAffineTransform(scaleX: grainSize * scale, y: grainSize * scale))
            .cropped(to: extent)
        guard let noise else { return image }
        let blend = CIFilter.overlayBlendMode()
        blend.inputImage = noise
        blend.backgroundImage = image
        return (blend.outputImage ?? image).cropped(to: extent)
    }

    /// Samples per channel in the curve lookup table handed to Core Image.
    static let curveSamples = 256

    /// Tone curves through CIColorCurves, evaluated in sRGB so the curve maps display values as in
    /// every other editor, not linear light.
    static func applyCurves(_ curves: Curves, to image: CIImage) -> CIImage {
        let tables = curves.lookupTables(count: curveSamples)
        var data = [Float32](repeating: 0, count: curveSamples * 3)
        for index in 0 ..< curveSamples {
            data[index * 3] = Float32(tables.red[index])
            data[index * 3 + 1] = Float32(tables.green[index])
            data[index * 3 + 2] = Float32(tables.blue[index])
        }
        let bytes = data.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let filter = CIFilter(name: "CIColorCurves"), let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(bytes, forKey: "inputCurvesData")
        filter.setValue(CIVector(x: 0, y: 1), forKey: "inputCurvesDomain")
        filter.setValue(colorSpace, forKey: "inputColorSpace")
        return filter.outputImage ?? image
    }

    // MARK: Sizes in pixels of the photo, multiplied by the scale of the image given

    /// Reach of the highlights and shadows recovery.
    static let toneRadius = 8.0
    /// Radius of the sharpening, and of the blur at the other end of the slider.
    static let sharpenRadius = 1.5
    static let softenRadius = 2.0
    /// Size of a grain.
    static let grainSize = 1.6

    /// How far the black point moves (in linear input or output) at the end of its slider.
    static let blackPointSpan = 0.15

    /// Maps the recipe's -1…+1 contrast to CIColorControls' multiplicative factor (1 = neutral).
    static func contrastFactor(_ value: Double) -> Float {
        Float(1 + value * 0.5)
    }

    /// Maps the recipe's -1…+1 saturation to CIColorControls' factor (0 = grayscale, 1 = neutral, 2 = double).
    static func saturationFactor(_ value: Double) -> Float {
        Float(1 + value)
    }
}
