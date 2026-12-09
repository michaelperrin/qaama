import CoreImage
import CoreImage.CIFilterBuiltins
import EditModel
import Foundation

/// Texture and clarity: contrast added to, or taken from, the details of one size, leaving the
/// overall tones where they are.
///
/// Both read the detail as the gap, in stops, between a pixel's luminance and a smoothed copy of
/// it, then brighten or darken the pixel by a share of that gap. Texture smooths over a few pixels
/// (pores, bark, fabric), clarity over a wide neighborhood with an edge-aware filter, so it lifts
/// local contrast without drawing halos along the horizon. Working in stops treats shadows and
/// highlights alike, and scaling the three channels by one gain keeps the colors.
///
/// The settings and the formulas are those of LightCraft (`crates/pipeline/src/finish.rs`,
/// `local_tone_delta`, and `craft-libs` `crates/develop/src/local.rs`; MIT or Apache 2.0,
/// github.com/storytold/lightcraft), rewritten with Core Image's own filters, without a custom
/// kernel: the functions of one value (logarithm, shape of the detail) are lookup tables built
/// once, and the slider only sets an exponent, so nothing is built per slider move.
///
/// Selective clarity is the same two bands with amounts of their own for the shadows, the midtones
/// and the highlights (`SelectiveClarity`): the amount a pixel gets is then read from the tones
/// around it, and multiplies its detail (see `rangedGain`). It shares the smoothed copies with the
/// sliders of the whole photo, which are the costly part.
nonisolated enum LocalContrast {
    // MARK: Settings, as in LightCraft

    /// Blur of the texture band, as a fraction of the image's long edge, and its floor in pixels.
    static let textureSigmaFraction = 0.0018
    static let minimumTextureSigma = 0.6
    /// Stops added per stop of detail by a full texture slider.
    static let textureStrength = 1.1
    /// Share of that strength a negative texture keeps: smoothing reads stronger than sharpening.
    static let negativeTextureShare = 0.67

    /// Reach of the clarity band, as a fraction of the image's long edge, and its floor in pixels.
    static let claritySigmaFraction = 0.012
    static let minimumClaritySigma = 1.0
    /// How much two tones must differ to count as an edge the clarity band keeps, in stops squared.
    static let clarityEpsilon = 0.8
    /// Stops added per stop of detail by a full clarity slider, in the midtones.
    static let clarityStrength = 0.85
    /// Largest detail clarity acts on, in stops.
    static let clarityLimit = 2.5
    /// Share of the clarity kept in the deepest shadows and the brightest highlights.
    static let clarityOutsideMidtones = 0.35
    /// Width, in stops around middle gray, of the tones that get the whole clarity.
    static let midtoneWidth = 3.2

    /// `texture` and `clarity` are the slider values, -1 (smoother) to +1 (crisper); `selective`
    /// holds the same for each tonal range.
    static func apply(texture: Double, clarity: Double, selective: SelectiveClarity? = nil, to image: CIImage) -> CIImage {
        let extent = image.extent
        let ranged = selective.flatMap { $0.isNeutral ? nil : $0 }
        guard texture != 0 || clarity != 0 || ranged != nil, !extent.isInfinite, extent.width >= 1, extent.height >= 1 else { return image }
        let rangedTexture = ranged.flatMap { amounts(\.texture, of: $0) }
        let rangedClarity = ranged.flatMap { amounts(\.clarity, of: $0) }
        let longEdge = max(extent.width, extent.height)
        let stops = encodedStops(of: image)
        // Both smooth a reduced copy of the image: what they blur away is not there to lose, and
        // the full-size image is then read once, by the reduction, instead of once per blur.
        let textureSigma = max(textureSigmaFraction * longEdge, minimumTextureSigma)
        let textureReduction = reduction(forSigma: textureSigma, pixelsKept: 2.5)
        let textureCopy = reduced(image, by: textureReduction)
        // The tones around each pixel, over the reach of the clarity: what its base starts from,
        // and what tells the tonal range of an area as a whole.
        let sigma = max(claritySigmaFraction * longEdge, minimumClaritySigma)
        let clarityReduction = max(reduction(forSigma: sigma, pixelsKept: 3), textureReduction)
        var wide: (copy: CIImage, mean: CIImage)?
        if clarity != 0 || ranged != nil {
            let copy = encodedStops(of: reduced(textureCopy, by: clarityReduction / textureReduction))
            wide = (copy, smoothed(copy, sigma: sigma / clarityReduction))
        }
        var gains: [CIImage] = []

        if texture != 0 || rangedTexture != nil {
            let smooth = enlarged(smoothed(encodedStops(of: textureCopy), sigma: textureSigma / textureReduction), to: extent)
            let fineDetail = detail(of: stops, against: smooth)
            if texture != 0 {
                let shape = curve(textureTable, domain: detailDomain, on: fineDetail)
                gains.append(raise(shape, to: textureStrength * textureAmount(texture.clamped(to: -1 ... 1)), scale: textureScale))
            }
            if let rangedTexture, let wide {
                let amounts = (textureAmount(rangedTexture.shadows), textureAmount(rangedTexture.midtones), textureAmount(rangedTexture.highlights))
                gains.append(rangedGain(amounts, around: wide.mean, detail: fineDetail, shape: textureSignedTable, gain: textureGainTable,
                                        scale: rangedTextureScale, extent: extent))
            }
        }

        if clarity != 0 || rangedClarity != nil, let wide {
            let base = edgeAwareBase(of: stops, reduced: wide.copy, mean: wide.mean, sigma: sigma / clarityReduction)
            let wideDetail = detail(of: stops, against: base)
            if clarity != 0 {
                let shape = curve(clarityTable, domain: detailDomain, on: wideDetail)
                let full = raise(shape, to: clarityStrength * clarity.clamped(to: -1 ... 1), scale: clarityScale)
                // Less of it away from the midtones, read on the local mean so an area is weighted as a whole.
                let blend = CIFilter.blendWithMask()
                blend.inputImage = full
                blend.backgroundImage = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
                blend.maskImage = curve(midtoneTable, domain: 0 ... 1, on: enlarged(wide.mean, to: extent))
                gains.append((blend.outputImage ?? full).cropped(to: extent))
            }
            if let rangedClarity {
                gains.append(rangedGain(rangedClarity, around: wide.mean, detail: wideDetail, shape: claritySignedTable, gain: clarityGainTable,
                                        scale: rangedClarityScale, extent: extent))
            }
        }

        guard let first = gains.first else { return image }
        return multiply(gains.dropFirst().reduce(first, multiply), image).cropped(to: extent)
    }

    /// What a texture slider asks of the band: a negative one keeps `negativeTextureShare` of it.
    static func textureAmount(_ slider: Double) -> Double {
        slider < 0 ? slider * negativeTextureShare : slider
    }

    // MARK: Luminance in stops

    /// Darkest and brightest luminance told apart, in stops from middle gray, and that gray in
    /// linear light. Outside, the detail reads as flat.
    static let stopsFloor = -10.0
    static let stopsSpan = 14.0
    static let middleGray = 0.18
    /// Entries of the lookup tables.
    static let tableSize = 1024

    /// The image's luminance in stops from middle gray, brought to 0…1 over `stopsSpan`, as an
    /// opaque gray image.
    static func encodedStops(of image: CIImage) -> CIImage {
        let weights = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        let luminance = CIFilter.colorMatrix()
        luminance.inputImage = image
        luminance.rVector = weights
        luminance.gVector = weights
        luminance.bVector = weights
        luminance.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        luminance.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        let positive = CIFilter.colorClamp()
        positive.inputImage = luminance.outputImage
        positive.minComponents = CIVector(x: 0, y: 0, z: 0, w: 1)
        positive.maxComponents = CIVector(x: 1e6, y: 1e6, z: 1e6, w: 1)
        // A table indexed by linear light would give the shadows a handful of entries: the cube
        // root spreads them first.
        let root = CIFilter.gammaAdjust()
        root.inputImage = positive.outputImage
        root.power = 1 / 3
        // Making the gray opaque gave it no bounds: back to the image's.
        return curve(stopsTable, domain: 0 ... rootCeiling, on: root.outputImage ?? image).cropped(to: image.extent)
    }

    /// Cube root of the brightest luminance the encoding tells apart.
    static let rootCeiling = cbrt(middleGray * exp2(stopsFloor + stopsSpan))

    static func encodedStops(ofLuminance luminance: Double) -> Double {
        ((log2(max(luminance, 1e-7) / middleGray) - stopsFloor) / stopsSpan).clamped(to: 0 ... 1)
    }

    private static let stopsTable = table { root in encodedStops(ofLuminance: root * root * root) }

    // MARK: Detail

    /// Largest gap between a pixel and its smoothed copy the tables cover, in stops.
    static let detailReach = 3.0
    /// Where `detail(of:against:)` puts gaps of ±`detailReach`.
    static var detailDomain: ClosedRange<Double> {
        0.5 - detailReach / (2 * stopsSpan) ... 0.5 + detailReach / (2 * stopsSpan)
    }

    /// `0.5 + (stops − smooth) / 2`: the signed gap, kept positive for the filters that follow.
    static func detail(of stops: CIImage, against smooth: CIImage) -> CIImage {
        let inverted = CIFilter.colorInvert()
        inverted.inputImage = smooth
        let mix = CIFilter.mix()
        mix.inputImage = stops
        mix.backgroundImage = inverted.outputImage
        mix.amount = 0.5
        return mix.outputImage ?? stops
    }

    /// Stops a full texture slider adds for a detail of `gap` stops, before `textureStrength`: the
    /// detail itself up to one stop, eased off on strong edges so they don't ring.
    static func textureShape(_ gap: Double) -> Double {
        gap.clamped(to: -1 ... 1) * (1 - 0.6 * smoothstep(0.4, 1.6, abs(gap)))
    }

    /// The same for clarity, before `clarityStrength` and the weight of the midtones.
    static func clarityShape(_ gap: Double) -> Double {
        gap.clamped(to: -clarityLimit ... clarityLimit)
    }

    /// Share of the clarity a tone gets, from its distance to middle gray in stops.
    static func midtoneWeight(stops: Double) -> Double {
        clarityOutsideMidtones + (1 - clarityOutsideMidtones) * exp(-(stops / midtoneWidth) * (stops / midtoneWidth))
    }

    /// The tables hold the gain of a slider at full strength, divided so it fits under 1; `raise`
    /// turns it into the gain of any strength.
    static let textureScale = 2.0
    static let clarityScale = exp2(clarityLimit + 0.5)

    private static let textureTable = table(over: detailDomain) { exp2(textureShape(($0 - 0.5) * 2 * stopsSpan)) / textureScale }
    private static let clarityTable = table(over: detailDomain) { exp2(clarityShape(($0 - 0.5) * 2 * stopsSpan)) / clarityScale }
    private static let midtoneTable = table(over: 0 ... 1) { midtoneWeight(stops: $0 * stopsSpan + stopsFloor) }

    /// `(shape × scale) ^ exponent`: two stops of gain at full strength are one at half. The only
    /// step that depends on the slider.
    static func raise(_ shape: CIImage, to exponent: Double, scale: Double) -> CIImage {
        let power = CIFilter.gammaAdjust()
        power.inputImage = shape
        power.power = Float(exponent)
        return scaled(power.outputImage ?? shape, by: pow(scale, exponent))
    }

    // MARK: Tonal ranges

    /// Stops from middle gray over which the shadows give way to the midtones, and the midtones to
    /// the highlights. On a display, the shadows end near 30 % and the highlights start near 70 %
    /// (-1.3 and +1.3 stops), each fading over two stops; white is at +2.5.
    static let shadowsFade = -2.3 ... -0.3
    static let highlightsFade = 0.3 ... 2.3

    /// One value per tonal range.
    typealias Ranged = (shadows: Double, midtones: Double, highlights: Double)

    /// Share of each tonal range in a tone, in stops from middle gray. The three add up to 1: the
    /// same amount in every range is that amount everywhere.
    static func rangeWeights(stops: Double) -> Ranged {
        let shadows = 1 - smoothstep(shadowsFade.lowerBound, shadowsFade.upperBound, stops)
        let highlights = smoothstep(highlightsFade.lowerBound, highlightsFade.upperBound, stops)
        return (shadows, 1 - shadows - highlights, highlights)
    }

    /// The amounts of one band in the three ranges, -1 to +1; nil when none is set.
    static func amounts(_ band: KeyPath<SelectiveClarity.Amounts, Double>, of selective: SelectiveClarity) -> Ranged? {
        let amounts = (selective.shadows[keyPath: band].clamped(to: -1 ... 1), selective.midtones[keyPath: band].clamped(to: -1 ... 1),
                       selective.highlights[keyPath: band].clamped(to: -1 ... 1))
        return amounts == (0, 0, 0) ? nil : amounts
    }

    /// Largest `textureShape`, which never goes beyond the stop it holds the detail to.
    static let textureReach = 1.0
    /// What the tables of gains are divided by, to fit under 1: the gain of the largest detail at
    /// full strength.
    static let rangedTextureScale = exp2(textureStrength * textureReach)
    static let rangedClarityScale = exp2(clarityStrength * clarityLimit)

    /// The shapes with their sign, brought to 0…1 around 0.5.
    private static let textureSignedTable = table(over: detailDomain) { 0.5 + textureShape(($0 - 0.5) * 2 * stopsSpan) / (2 * textureReach) }
    private static let claritySignedTable = table(over: detailDomain) { 0.5 + clarityShape(($0 - 0.5) * 2 * stopsSpan) / (2 * clarityLimit) }
    /// The gain of `amount × shape`, read at `0.5 + amount × shape / 2` with both from -1 to +1.
    private static let textureGainTable = table(over: 0 ... 1) { exp2(textureStrength * textureReach * (2 * $0 - 1)) / rangedTextureScale }
    private static let clarityGainTable = table(over: 0 ... 1) { exp2(clarityStrength * clarityLimit * (2 * $0 - 1)) / rangedClarityScale }

    /// The gain of one band whose amount depends on the tones around each pixel: `amounts` of the
    /// three ranges, weighted by the share of each in `mean` (the local mean of the reduced copy,
    /// so an area is weighted as a whole and the fade from one range to the next carries no detail
    /// of its own).
    ///
    /// The gain in stops is the product `amount × shape` of two images with a sign. Both are kept
    /// in 0…1, as `a = (1 + amount) / 2` and `s = (1 + shape) / 2`, and
    /// `a × s + (1 − a) × (1 − s) = (1 + amount × shape) / 2`: two products of positive numbers,
    /// which one multiplication works out in two channels, then their sum. The only table made per
    /// slider position is the amount of each tone (`amountTable`).
    static func rangedGain(_ amounts: Ranged, around mean: CIImage, detail: CIImage, shape: Data, gain: Data, scale: Double,
                           extent: CGRect) -> CIImage
    {
        let amount = curve(amountTable(amounts), domain: 0 ... 1, on: mean)
        let product = multiply(enlarged(withComplement(amount), to: extent), withComplement(curve(shape, domain: detailDomain, on: detail)))
        let weights = CIVector(x: 1, y: 1, z: 0, w: 0)
        let sum = CIFilter.colorMatrix()
        sum.inputImage = product
        sum.rVector = weights
        sum.gVector = weights
        sum.bVector = weights
        return scaled(curve(gain, domain: 0 ... 1, on: sum.outputImage ?? product), by: scale).cropped(to: extent)
    }

    /// `(1 + amount) / 2` for each tone the encoding tells apart, `amount` being what the tone gets
    /// of the three ranges' amounts. Made at each slider position: three products per entry, from
    /// shares worked out once (0.2 ms in a Debug build when it called `rangeWeights` per entry).
    static func amountTable(_ amounts: Ranged) -> Data {
        let shadows = Float32(amounts.shadows / 2), midtones = Float32(amounts.midtones / 2), highlights = Float32(amounts.highlights / 2)
        var samples = [Float32](repeating: 0, count: tableSize * 3)
        samples.withUnsafeMutableBufferPointer { samples in
            rangeShares.withUnsafeBufferPointer { shares in
                for entry in stride(from: 0, to: tableSize * 3, by: 3) {
                    let value = 0.5 + shares[entry] * shadows + shares[entry + 1] * midtones + shares[entry + 2] * highlights
                    samples[entry] = value
                    samples[entry + 1] = value
                    samples[entry + 2] = value
                }
            }
        }
        return samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// `rangeWeights` of each entry of a table over the encoded stops: shadows, midtones, highlights.
    private static let rangeShares: [Float32] = (0 ..< tableSize).flatMap { index in
        let weights = rangeWeights(stops: Double(index) / Double(tableSize - 1) * stopsSpan + stopsFloor)
        return [Float32(weights.shadows), Float32(weights.midtones), Float32(weights.highlights)]
    }

    /// A gray `v` as `v` in the red channel and `1 − v` in the green one.
    private static func withComplement(_ gray: CIImage) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = gray
        filter.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: -1, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        filter.biasVector = CIVector(x: 0, y: 1, z: 0, w: 0)
        return (filter.outputImage ?? gray).cropped(to: gray.extent)
    }

    // MARK: Clarity's base

    /// The tones without their local contrast: smoothed, but not across the edges between areas of
    /// different tones. This is the guided filter (He, Sun and Tang, 2010) with the image as its
    /// own guide, `base = keep × stops + rest`: where the tones vary little against
    /// `clarityEpsilon`, `keep` is near 0 and the base is the local mean; along an edge it is near
    /// 1 and the base follows the image. `keep` and `rest` are smooth, so they are worked out on
    /// the reduced copy (the fast guided filter, He and Sun, 2015), over `sigma` of its pixels,
    /// and only the last step runs at full size. `mean` is the plain local mean of the reduced copy.
    ///
    /// Core Image's own `CIGuidedFilter` was tried first: it reduces its guide without averaging
    /// it, and a fine pattern came back as waves stronger than the pattern itself.
    static func edgeAwareBase(of stops: CIImage, reduced small: CIImage, mean: CIImage, sigma: Double) -> CIImage {
        let extent = stops.extent
        // The variance from the gaps to the local mean: small numbers, which half floats hold
        // precisely, where the mean of the squares minus the square of the mean would not be.
        let gap = CIFilter.colorAbsoluteDifference()
        gap.inputImage = small
        gap.inputImage2 = mean
        let variance = smoothed(multiply(gap.outputImage ?? small, gap.outputImage ?? small), sigma: sigma)
        let epsilon = clarityEpsilon / (stopsSpan * stopsSpan)
        let padded = CIFilter.colorMatrix()
        padded.inputImage = variance
        padded.biasVector = CIVector(x: epsilon, y: epsilon, z: epsilon, w: 0)
        let ratio = CIFilter.divideBlendMode()
        ratio.inputImage = padded.outputImage?.cropped(to: small.extent)
        ratio.backgroundImage = variance
        let keep = (ratio.outputImage ?? variance).cropped(to: small.extent)
        let inverted = CIFilter.colorInvert()
        inverted.inputImage = keep
        let rest = multiply(inverted.outputImage ?? keep, mean).cropped(to: small.extent)

        // keep × stops + rest, as twice their average: the compositing filters that add would add
        // the alphas too.
        let sum = CIFilter.mix()
        sum.inputImage = multiply(enlarged(smoothed(keep, sigma: sigma), to: extent), stops)
        sum.backgroundImage = enlarged(smoothed(rest, sigma: sigma), to: extent)
        sum.amount = 0.5
        return scaled(sum.outputImage ?? stops, by: 2).cropped(to: extent)
    }

    // MARK: Reduced copies

    /// Largest reduction of the copy a blur is worked out on.
    static let largestReduction = 16.0

    /// How many times smaller an image can be made before a blur of `sigma` pixels, keeping the
    /// blur at least `pixelsKept` pixels wide on the copy: a power of two, 1 for no reduction.
    static func reduction(forSigma sigma: Double, pixelsKept: Double) -> Double {
        var reduction = 1.0
        while reduction < largestReduction, sigma / (reduction * 2) >= pixelsKept {
            reduction *= 2
        }
        return reduction
    }

    /// A copy `factor` times smaller, each pixel the average of those it stands for: one pixel in
    /// sixteen picked as it is would put the photo's noise in what is meant to be smooth.
    static func reduced(_ image: CIImage, by factor: Double) -> CIImage {
        guard factor > 1 else { return image }
        // The first halving as a plain scale, which reads four pixels for one and runs in a single
        // pass over the full-size image; Core Image's own reduction takes two passes per halving.
        // Held at its borders first. Core Image merges this scale with the one that fits the photo
        // in the view, and the result reads beyond the image: anything with grain got a band a fifth
        // lighter and a few pixels wide along its borders when the copy is used as it is (a factor
        // of 2: photos 2800 to 5500 pixels long, and the proxies of larger ones).
        let extent = image.extent
        let half = image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
            .cropped(to: CGRect(x: extent.minX / 2, y: extent.minY / 2, width: extent.width / 2, height: extent.height / 2))
        guard factor > 2 else { return half }
        let scale = CIFilter.lanczosScaleTransform()
        scale.inputImage = half
        scale.scale = Float(2 / factor)
        scale.aspectRatio = 1
        guard let small = scale.outputImage, small.extent.width >= 1, small.extent.height >= 1 else { return half }
        return small
    }

    /// A reduced copy back at the size and place of the image it came from.
    static func enlarged(_ small: CIImage, to extent: CGRect) -> CIImage {
        let from = small.extent
        guard from != extent else { return small }
        let transform = CGAffineTransform(translationX: -from.minX, y: -from.minY)
            .concatenating(CGAffineTransform(scaleX: extent.width / from.width, y: extent.height / from.height))
            .concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY))
        return small.clampedToExtent().transformed(by: transform).cropped(to: extent)
    }

    /// Blurred within its own bounds: the borders are held, not faded to nothing.
    static func smoothed(_ image: CIImage, sigma: Double) -> CIImage {
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = image.clampedToExtent()
        blur.radius = Float(sigma)
        return (blur.outputImage ?? image).cropped(to: image.extent)
    }

    // MARK: Helpers

    static func smoothstep(_ low: Double, _ high: Double, _ value: Double) -> Double {
        let t = ((value - low) / (high - low)).clamped(to: 0 ... 1)
        return t * t * (3 - 2 * t)
    }

    /// `function` sampled over `domain`, the same in the three channels, as `CIColorCurves` reads it.
    private static func table(over domain: ClosedRange<Double> = 0 ... rootCeiling, _ function: (Double) -> Double) -> Data {
        var samples = [Float32](repeating: 0, count: tableSize * 3)
        for index in 0 ..< tableSize {
            let input = domain.lowerBound + (domain.upperBound - domain.lowerBound) * Double(index) / Double(tableSize - 1)
            let value = Float32(function(input))
            samples[index * 3] = value
            samples[index * 3 + 1] = value
            samples[index * 3 + 2] = value
        }
        return samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Applies a table to a gray image. The table is read in linear values, which a gray keeps in
    /// any linear working space; inputs outside `domain` take the table's ends.
    private static func curve(_ table: Data, domain: ClosedRange<Double>, on image: CIImage) -> CIImage {
        guard let filter = CIFilter(name: "CIColorCurves"), let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(table, forKey: "inputCurvesData")
        filter.setValue(CIVector(x: domain.lowerBound, y: domain.upperBound), forKey: "inputCurvesDomain")
        filter.setValue(linear, forKey: "inputColorSpace")
        return filter.outputImage ?? image
    }

    /// The three channels multiplied by `factor`.
    private static func scaled(_ image: CIImage, by factor: Double) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: factor, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: factor, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: factor, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return filter.outputImage ?? image
    }

    private static func multiply(_ a: CIImage, _ b: CIImage) -> CIImage {
        let filter = CIFilter.multiplyCompositing()
        filter.inputImage = a
        filter.backgroundImage = b
        return filter.outputImage ?? b
    }
}

private nonisolated extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
