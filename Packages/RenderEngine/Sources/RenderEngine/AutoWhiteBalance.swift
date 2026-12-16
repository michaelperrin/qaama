import CoreImage
import CoreImage.CIFilterBuiltins
import simd

/// The automatic white balance: the color of the light a photo was taken under, estimated from the
/// whole image, then the setting that turns it gray (`WhiteBalance.neutralizing`, as the neutral
/// gray picker does with the spot it is given).
///
/// The estimate follows two published methods. Shades of Gray (Finlayson and Trezzi, 2004) gives a
/// first guess: a mean in which bright pixels count more, so a large colored area pulls less than
/// in a plain average (gray world). The guess is then refined on the pixels that look gray once it
/// is taken out, as gray-pixel methods do: a lawn or a red wall drops out, the neutral surfaces of
/// the scene stay. Clipped pixels (white whatever the light) and those too dark to tell from noise
/// are left out from the start.
///
/// A scene whose light is itself colored (a sunset, a candle) is made neutral too: no estimate tells
/// that light from a cast. The result is a starting point for the sliders.
nonisolated extension WhiteBalance {
    /// The setting that turns gray the light `image` was taken under, or nil when the image holds
    /// nothing to tell it from (all dark or all clipped). `image` is what the white balance is
    /// applied to; `mask`, when given, says how much each part counts (a masked layer's mask, in
    /// the image's coordinates), and nothing outside it counts.
    ///
    /// Renders the image reduced to `analysisSide` pixels: call it off the main actor. `context` is
    /// one that already holds the image decoded (the canvas's).
    public static func automatic(_ image: CIImage, within mask: CIImage? = nil, context: CIContext? = nil) -> Setting? {
        illuminant(of: image, within: mask, context: context ?? automaticContext).flatMap(neutralizing)
    }

    /// The estimated color of the light, in the working space (linear), its brightest channel at one.
    static func illuminant(of image: CIImage, within mask: CIImage?, context: CIContext) -> SIMD3<Double>? {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return nil }
        // The mask goes into the alpha: a weighted pixel comes out premultiplied by its weight, and
        // both survive the reduction together.
        var weighted = image
        if let mask {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = image
            blend.backgroundImage = CIImage.empty()
            blend.maskImage = mask
            weighted = (blend.outputImage ?? image).cropped(to: extent)
        }
        // Halved until near the size wanted, then scaled the rest of the way, bilinear all along:
        // every pixel is a mean of the ones it covers. Lanczos was tried: its lobes overshoot next to
        // an edge, past the clipped white, which then no longer read as the brightest and counted.
        // Held at its borders first, so the reduction doesn't darken them with what is outside.
        var reduced = weighted.clampedToExtent()
        var scale = 1.0
        let side = max(extent.width, extent.height)
        while side * scale > analysisSide * 2 {
            reduced = reduced.samplingLinear().transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
            scale /= 2
        }
        let rest = min(1, analysisSide / (side * scale))
        reduced = reduced.samplingLinear().transformed(by: CGAffineTransform(scaleX: rest, y: rest))
        scale *= rest
        let bounds = CGRect(x: extent.minX * scale, y: extent.minY * scale, width: extent.width * scale, height: extent.height * scale).integral
        guard bounds.width >= 1, bounds.height >= 1 else { return nil }
        let width = Int(bounds.width), height = Int(bounds.height)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(reduced.cropped(to: bounds), toBitmap: &pixels, rowBytes: width * 4 * MemoryLayout<Float>.size, bounds: bounds,
                       format: .RGBAf, colorSpace: nil)
        return illuminant(ofPremultiplied: pixels)
    }

    /// The estimate on RGBA pixels, premultiplied by how much each counts (its alpha).
    static func illuminant(ofPremultiplied pixels: [Float]) -> SIMD3<Double>? {
        var colors: [SIMD3<Double>] = []
        var weights: [Double] = []
        colors.reserveCapacity(pixels.count / 4)
        weights.reserveCapacity(pixels.count / 4)
        var brightest = 0.0
        for index in stride(from: 0, to: pixels.count - 3, by: 4) {
            let alpha = Double(pixels[index + 3])
            guard alpha > minimumWeight else { continue }
            // The reduction's lobes can dip under zero next to an edge.
            let color = simd_max(SIMD3(Double(pixels[index]), Double(pixels[index + 1]), Double(pixels[index + 2])) / alpha, .zero)
            colors.append(color)
            weights.append(min(alpha, 1))
            brightest = max(brightest, color.max())
        }
        // Clipped wherever the brightest pixels reach: 1 for most images, more for a RAW. A pixel
        // is clipped when two channels or more are there: white whatever the light, where the
        // brightest surface of a scene under a colored light reaches it with one channel only.
        let ceiling = brightest * clippedShare
        var kept: [Int] = []
        for index in colors.indices {
            let color = colors[index]
            let atCeiling = (color.x >= ceiling ? 1 : 0) + (color.y >= ceiling ? 1 : 0) + (color.z >= ceiling ? 1 : 0)
            if atCeiling < 2, color.sum() / 3 >= darkestUsable {
                kept.append(index)
            }
        }
        guard !kept.isEmpty, var estimate = minkowskiMean(of: kept, colors: colors, weights: weights, power: shadesOfGrayPower) else { return nil }

        // Gray once the estimate is taken out, closer to gray at each round.
        let totalWeight = kept.reduce(0) { $0 + weights[$1] }
        for tolerance in grayTolerances {
            let grays = kept.filter { index in
                let balanced = colors[index] / estimate
                return (balanced.max() - balanced.min()) / balanced.max() < tolerance
            }
            guard grays.reduce(0, { $0 + weights[$1] }) >= totalWeight * minimumGrayShare,
                  let refined = minkowskiMean(of: grays, colors: colors, weights: weights, power: 1) else { break }
            estimate = refined
        }
        return estimate
    }

    /// The weighted mean of the colors at `indices`, each channel to the power `power`, scaled for
    /// its brightest channel to be one. Nil when nothing has any color.
    private static func minkowskiMean(of indices: [Int], colors: [SIMD3<Double>], weights: [Double], power: Double) -> SIMD3<Double>? {
        var sum = SIMD3<Double>.zero, total = 0.0
        for index in indices {
            let color = colors[index]
            sum += weights[index] * SIMD3(pow(color.x, power), pow(color.y, power), pow(color.z, power))
            total += weights[index]
        }
        guard total > 0 else { return nil }
        let mean = sum / total
        let estimate = SIMD3(pow(mean.x, 1 / power), pow(mean.y, 1 / power), pow(mean.z, 1 / power))
        guard estimate.min() > 0 else { return nil }
        return estimate / estimate.max()
    }

    /// Pixels of the long side the image is reduced to: plenty to tell the light, a few
    /// milliseconds to read.
    private static let analysisSide = 256.0
    /// Under this weight, a pixel is outside the mask.
    private static let minimumWeight = 0.01
    /// A channel this close to the image's brightest is at the ceiling.
    private static let clippedShare = 0.97
    /// Lightness under which, in linear light, a color is too much noise to count.
    private static let darkestUsable = 0.01
    /// Shades of Gray's power: 6 is what its authors found best across their test images.
    private static let shadesOfGrayPower = 6.0
    /// How far from gray a pixel may be, as a share of its brightest channel, round after round.
    private static let grayTolerances = [0.25, 0.15, 0.08]
    /// The refinement stops when fewer pixels than this share look gray: too few to trust.
    private static let minimumGrayShare = 0.02

    private static let automaticContext = CIContext(options: [.cacheIntermediates: false, .name: "Qaama auto white balance"])
}
