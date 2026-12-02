import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Luminance distribution of an image per channel, 256 bins each, normalized so the tallest bin is 1.
public nonisolated struct Histogram: Hashable, Sendable {
    public static let binCount = 256

    public let red: [Float]
    public let green: [Float]
    public let blue: [Float]
    /// Where the image holds pure black or pure white pixels (see `ClippingOverlay`).
    public let clipping: ClippingZones

    public init(red: [Float], green: [Float], blue: [Float], clipping: ClippingZones = []) {
        self.red = red
        self.green = green
        self.blue = blue
        self.clipping = clipping
    }

    /// Per-channel maximum over the three channels, for drawing them on one scale.
    public var luminance: [Float] {
        (0 ..< Self.binCount).map { max(red[$0], green[$0], blue[$0]) }
    }
}

/// Computes histograms with Core Image's area histogram filter, on a reduced copy of the image so the
/// cost stays flat whatever the photo size.
public nonisolated enum HistogramComputer {
    private static let context = CIContext(options: [.cacheIntermediates: false, .name: "Qaama histogram"])
    /// Long edge of the sample the histogram is computed on.
    static let sampleSize: CGFloat = 512

    public static func compute(_ image: CIImage) -> Histogram? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, !extent.isInfinite else { return nil }
        let scale = min(1, sampleSize / max(extent.width, extent.height))
        // Core Image works in linear, extended-range light; a histogram is read in display values, so encode
        // to sRGB and clamp: blown-out pixels must pile up in the last bin instead of being dropped.
        // Reduced with a real filter, which averages the pixels it gathers, as the grid's thumbnails
        // are: a plain scale picks one pixel in a few and keeps their noise, which spreads the
        // tones over more bins and drew the same photo flatter in the editor than in the grid.
        // Held at its borders first, which the filter would otherwise read beyond.
        let reduced = scale < 1 ? image.clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            .cropped(to: CGRect(x: extent.minX * scale, y: extent.minY * scale, width: extent.width * scale, height: extent.height * scale).integral)
            : image
        let sample = reduced
            .applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
            ])

        let filter = CIFilter.areaHistogram()
        filter.inputImage = sample
        filter.extent = sample.extent
        filter.count = Histogram.binCount
        filter.scale = 1
        guard let output = filter.outputImage else { return nil }

        var pixels = [Float](repeating: 0, count: Histogram.binCount * 4)
        context.render(output, toBitmap: &pixels, rowBytes: Histogram.binCount * 4 * MemoryLayout<Float>.size,
                       bounds: CGRect(x: 0, y: 0, width: Histogram.binCount, height: 1), format: .RGBAf, colorSpace: nil)

        var red = [Float](repeating: 0, count: Histogram.binCount)
        var green = red
        var blue = red
        for bin in 0 ..< Histogram.binCount {
            red[bin] = pixels[bin * 4]
            green[bin] = pixels[bin * 4 + 1]
            blue[bin] = pixels[bin * 4 + 2]
        }
        guard let peak = top(of: [red, green, blue]) else { return nil }
        func normalized(_ bins: [Float]) -> [Float] {
            bins.map { min($0 / peak, 1) }
        }
        return Histogram(red: normalized(red), green: normalized(green), blue: normalized(blue),
                         clipping: ClippingOverlay.zones(in: reduced))
    }

    /// Bins left out of the scale at each end: clipped and nearly clipped tones pile up there, and
    /// the clipping triangles tell about them.
    static let endMargin = 4
    /// Bins on each side averaged with a bin before its height counts for the scale.
    static let smoothingRadius = 2

    /// The height drawn as the top of the histogram: the tallest of the channels once each is
    /// averaged over a few neighboring bins, the ends left out. Taking the tallest single bin made
    /// the scale hang on one narrow spike, whose height moves with the slightest difference in how
    /// an image was reduced: the grid's thumbnail and the editor's render of the same photo were
    /// drawn at visibly different scales (seen with a spike of near-black blues). What stands above
    /// is capped at the top. Nil for an empty histogram.
    static func top(of channels: [[Float]]) -> Float? {
        // Windows that stay inside the interior: the ends take no part, not even as neighbors.
        let centers = (endMargin + smoothingRadius) ..< (Histogram.binCount - endMargin - smoothingRadius)
        let width = Float(2 * smoothingRadius + 1)
        var peak: Float = 0
        for bins in channels {
            // A sliding window: one pass, no allocation.
            var sum: Float = 0
            for bin in (centers.lowerBound - smoothingRadius) ..< (centers.lowerBound + smoothingRadius) {
                sum += bins[bin]
            }
            for bin in centers {
                sum += bins[bin + smoothingRadius]
                peak = max(peak, sum / width)
                sum -= bins[bin - smoothingRadius]
            }
        }
        if peak == 0 {
            // Nothing but the ends (a black or white image): its tallest bin.
            peak = channels.map { $0.max() ?? 0 }.max() ?? 0
        }
        return peak > 0 ? peak : nil
    }
}
