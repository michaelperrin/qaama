import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// The red tint that shows a mask on the canvas: as strong as the mask at each point.
///
/// The image and the tint are mixed as they are encoded for display, not in the linear light the
/// pipeline works in: there a mask at 30 % over white gives a red no eye tells from white, and the
/// fade of a gradient vanished over a bright sky while it showed over the darker parts. Encoded,
/// the tint grows with the mask as evenly on white as on black. Highlights beyond white are
/// brought back to it first, or they would swallow the tint the same way.
public nonisolated enum MaskTint {
    /// How much of the tint shows where the mask is whole.
    static let strength = 0.55

    /// `image` under the tint of `mask` (white where selected), both of the same extent.
    public static func apply(_ mask: CIImage, to image: CIImage) -> CIImage {
        let extent = image.extent
        let red = encoded(CIImage(color: CIColor(red: 1, green: 0.15, blue: 0.1, alpha: strength)).cropped(to: extent))
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = image
        let photo = encoded(clamp.outputImage ?? image)
        // The tint laid over the photo, then as much of that as the mask says: handed to the
        // blend alone, a translucent tint replaces the photo and lets the canvas show through.
        let blend = CIFilter.blendWithMask()
        blend.inputImage = red.composited(over: photo)
        blend.backgroundImage = photo
        blend.maskImage = mask
        guard let tinted = blend.outputImage else { return image }
        let decode = CIFilter.sRGBToneCurveToLinear()
        decode.inputImage = tinted
        return (decode.outputImage ?? image).cropped(to: extent)
    }

    private static func encoded(_ image: CIImage) -> CIImage {
        let encode = CIFilter.linearToSRGBToneCurve()
        encode.inputImage = image
        return encode.outputImage ?? image
    }
}
