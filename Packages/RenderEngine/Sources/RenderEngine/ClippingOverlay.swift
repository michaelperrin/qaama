import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// The two ends of the tonal range where a photo holds no detail any more.
public nonisolated struct ClippingZones: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Pure black: the three channels at zero.
    public static let shadows = ClippingZones(rawValue: 1 << 0)
    /// Pure white: the three channels at their maximum.
    public static let highlights = ClippingZones(rawValue: 1 << 1)
    public static let all: ClippingZones = [.shadows, .highlights]
}

/// The clipped zones tinted on the canvas: those switched on by a click, which stay while the photo
/// is edited, and the one under the pointer.
public nonisolated struct ClippingHighlight: Hashable, Sendable {
    public var pinned: ClippingZones
    public var hovered: ClippingZones

    public init(pinned: ClippingZones = [], hovered: ClippingZones = []) {
        self.pinned = pinned
        self.hovered = hovered
    }

    public var zones: ClippingZones {
        pinned.union(hovered)
    }
}

/// Finds the pixels of an image that are pure black or pure white once encoded for display, to tint
/// them on the canvas and to tell the histogram whether there are any.
///
/// A pixel counts when its three channels fall in the first or the last of the histogram's bins:
/// what an 8-bit export writes as 0 or 255. One blown-out channel alone is a saturated color, not
/// a clipped zone, and the histogram's walls already show it.
public nonisolated enum ClippingOverlay {
    private static let context = CIContext(options: [.cacheIntermediates: false, .name: "Qaama clipping"])
    /// Display value under which a channel is black, and its counterpart from white.
    private static let threshold = 1 / CGFloat(Histogram.binCount)
    /// Turns the distance to the threshold into a mask that is 0 or 1 within a ten-thousandth of it.
    private static let steepness: CGFloat = 10000

    /// The image with its pure blacks tinted blue and its pure whites tinted red, for the zones asked.
    public static func apply(_ zones: ClippingZones, to image: CIImage) -> CIImage {
        var result = image
        if zones.contains(.shadows) {
            result = tinted(result, with: CIColor(red: 0.1, green: 0.35, blue: 1), where: mask(of: .shadows, in: image))
        }
        if zones.contains(.highlights) {
            result = tinted(result, with: CIColor(red: 1, green: 0.15, blue: 0.1), where: mask(of: .highlights, in: image))
        }
        return result
    }

    /// The zones of which the image holds at least one pixel.
    public static func zones(in image: CIImage) -> ClippingZones {
        var zones: ClippingZones = []
        if share(of: .shadows, in: image) > 0 {
            zones.insert(.shadows)
        }
        if share(of: .highlights, in: image) > 0 {
            zones.insert(.highlights)
        }
        return zones
    }

    /// Share of the image's pixels, 0 to 1, that are in one zone.
    static func share(of zone: ClippingZones, in image: CIImage) -> Float {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, !extent.isInfinite else { return 0 }
        let average = CIFilter.areaAverage()
        average.inputImage = mask(of: zone, in: image)
        average.extent = extent
        guard let output = average.outputImage else { return 0 }
        var pixel = [Float](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4 * MemoryLayout<Float>.size,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return pixel[0]
    }

    /// White where the image is in one zone (`.shadows` or `.highlights`), black elsewhere.
    static func mask(of zone: ClippingZones, in image: CIImage) -> CIImage {
        // Core Image works in linear light; clipping is judged on display values, as the histogram is.
        let encoded = image.applyingFilter("CILinearToSRGBToneCurve")
        // All three channels under the threshold means the largest is; all three above, the smallest.
        let isShadows = zone == .shadows
        let extreme = encoded.applyingFilter(isShadows ? "CIMaximumComponent" : "CIMinimumComponent")
        let slope = isShadows ? -steepness : steepness
        let offset = isShadows ? steepness * threshold : -steepness * (1 - threshold)
        let row = CIVector(x: slope, y: 0, z: 0, w: 0)
        return extreme
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": row, "inputGVector": row, "inputBVector": row,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: offset, y: offset, z: offset, w: 0),
            ])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
            ])
    }

    private static func tinted(_ image: CIImage, with color: CIColor, where mask: CIImage) -> CIImage {
        let blend = CIFilter.blendWithMask()
        blend.inputImage = CIImage(color: color).cropped(to: image.extent)
        blend.backgroundImage = image
        blend.maskImage = mask
        return (blend.outputImage ?? image).cropped(to: image.extent)
    }
}
