import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// Encodes a rendered image to a JPEG, as the previews and the saves for Photos need it. Runs off
/// the main actor: full-size rendering takes time.
///
/// Kept apart from `ExportRenderer.encode` (which writes metadata and other formats): Core Image's
/// own JPEG encoder is several times faster than a CGImage through ImageIO (measured on a
/// 2048-pixel image: 3.8 ms against 27 ms).
public nonisolated enum ImageExporter {
    public enum ExportError: Error, LocalizedError {
        case encodingFailed

        public var errorDescription: String? {
            "The image couldn't be encoded."
        }
    }

    /// The context every encode renders through, exports included. Made once: a context per call
    /// cost 10 to 12 ms of a 2048-pixel encode that takes under 4 ms in a kept one. Core Image
    /// contexts are safe to use from several threads at once.
    static let context = CIContext(options: [.cacheIntermediates: false, .name: "Qaama export"])

    /// Full-resolution JPEG in sRGB, as most viewers expect.
    public static func jpegData(for image: CIImage, quality: Double = 0.92) throws -> Data {
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality,
        ]
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let data = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: options)
        else {
            throw ExportError.encodingFailed
        }
        return data
    }
}
