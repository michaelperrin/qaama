import CoreGraphics
import CoreImage
import EditModel
import Foundation

/// A mask drawn small, white where it selects, for the list of masks: what tells two masks of the
/// same kind apart at a glance.
///
/// Drawn on a reduced copy of the photo, not reduced afterwards: a range of luminance or of color
/// reads the photo's pixels, and a few thousand of them tell the same shape as millions. The
/// thumbnail shows the photo's frame as it is cropped, as the canvas does.
public nonisolated enum MaskThumbnail {
    /// The long edge of the copy the mask is drawn on, in pixels: enough for a tile of the list on
    /// a Retina screen, a crop taking a part of it included.
    static let longEdge: CGFloat = 192

    private static let context = CIContext(options: [.cacheIntermediates: false, .name: "Qaama mask thumbnails"])

    /// The thumbnail of `mask` on `source`, the photo or its proxy before any geometry; `resolved`
    /// holds the model-based components by id. Nil when the mask selects nothing that can be drawn
    /// yet (a model-based mask still being computed, every component off). Blocking: call off the
    /// main actor.
    public static func render(_ mask: Mask, source: CIImage, geometry: Geometry?, resolved: [UUID: CIImage] = [:]) -> CGImage? {
        let extent = source.extent
        guard !extent.isInfinite, extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, longEdge / max(extent.width, extent.height))
        // Held at its borders first: the scale would otherwise read beyond the image.
        let small = source.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: CGRect(x: (extent.minX * scale).rounded(), y: (extent.minY * scale).rounded(),
                                width: max(1, (extent.width * scale).rounded()), height: max(1, (extent.height * scale).rounded())))
        let reference = geometry.map { GeometryRenderer.straighten(small, with: $0) } ?? small
        guard var image = MaskRenderer.render(mask, reference: reference, original: small.extent, geometry: geometry, resolved: resolved) else { return nil }
        if let geometry {
            image = GeometryRenderer.crop(image, with: geometry)
        }
        // Over black: a mask is a weight, and what a component left transparent selects nothing.
        // And the weight itself as the gray shown, half a mask as a middle gray: read as linear
        // light, a fade would look nearly white for most of its length.
        let opaque = image.composited(over: CIImage(color: .black).cropped(to: image.extent))
            .applyingFilter("CISRGBToneCurveToLinear")
        return context.createCGImage(opaque, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
