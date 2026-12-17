import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import EditModel

/// Applies a recipe's geometry in two steps: `straighten` gives the reference image masks are
/// defined in (flipped, turned, corrected for perspective, straightened, trimmed of empty corners);
/// `crop` cuts the final frame.
/// Output extents start at the origin so the adjustments and the canvas see plain images.
public nonisolated enum GeometryRenderer {
    public static func apply(_ geometry: Geometry, to image: CIImage) -> CIImage {
        crop(straighten(image, with: geometry), with: geometry)
    }

    /// Flip, quarter turns, perspective and straightening, cropped to the safe area (no empty corners).
    public static func straighten(_ image: CIImage, with geometry: Geometry) -> CIImage {
        var output = image
        if geometry.isFlippedHorizontally {
            output = output.transformed(by: CGAffineTransform(scaleX: -1, y: 1)).movedToOrigin()
        }
        if geometry.quarterTurns != 0 {
            // Clockwise turns are negative rotations in Core Image's counterclockwise convention.
            let radians = -Double(geometry.quarterTurns) * .pi / 2
            output = output.transformed(by: CGAffineTransform(rotationAngle: radians)).movedToOrigin()
        }
        if geometry.hasPerspective {
            return corrected(output, with: geometry)
        }
        guard geometry.angle != 0 else { return output }
        let straight = output.extent
        output = output.transformed(by: CGAffineTransform(rotationAngle: -geometry.angle * .pi / 180)).movedToOrigin()
        let safe = safeArea(for: straight.size, rotatedExtent: output.extent, degrees: geometry.angle)
        return output.cropped(to: safe.integral).movedToOrigin()
    }

    /// Perspective and straightening in one projective transform, cropped to the frame
    /// `ReferenceFrame` keeps, which the point mappings of masks and retouches use too.
    private static func corrected(_ turned: CIImage, with geometry: Geometry) -> CIImage {
        let extent = turned.extent
        let frame = ReferenceFrame(geometry: geometry, width: extent.width, height: extent.height)
        // The frame's coordinates are from the center, y pointing down; Core Image's from the
        // bottom-left, y pointing up.
        func point(_ p: SIMD2<Double>) -> CGPoint {
            CGPoint(x: p.x + extent.width / 2, y: extent.height / 2 - p.y)
        }
        let filter = CIFilter.perspectiveTransformWithExtent()
        // Held at its borders: the edge of the frame samples just outside the photo.
        filter.inputImage = turned.clampedToExtent()
        filter.extent = extent
        filter.topLeft = point(frame.corners[0])
        filter.topRight = point(frame.corners[1])
        filter.bottomRight = point(frame.corners[2])
        filter.bottomLeft = point(frame.corners[3])
        let kept = frame.keptRect
        let rect = CGRect(x: kept.origin.x + extent.width / 2, y: extent.height / 2 - kept.origin.y - kept.size.y,
                          width: kept.size.x, height: kept.size.y)
        guard let output = filter.outputImage else { return turned }
        return output.cropped(to: rect.integral).movedToOrigin()
    }

    /// The crop frame, expressed in the reference image's unit coordinates (origin top-left).
    public static func crop(_ reference: CIImage, with geometry: Geometry) -> CIImage {
        guard !geometry.crop.isFull else { return reference }
        return reference.cropped(to: cropRect(of: geometry, in: reference.extent)).movedToOrigin()
    }

    /// The crop frame in pixels of the reference image, whose extent is given.
    static func cropRect(of geometry: Geometry, in extent: CGRect) -> CGRect {
        let crop = geometry.crop
        guard !crop.isFull else { return extent }
        // The crop's origin is at the top-left; Core Image's is at the bottom-left.
        return CGRect(
            x: extent.minX + crop.x * extent.width,
            y: extent.minY + (1 - crop.y - crop.height) * extent.height,
            width: crop.width * extent.width,
            height: crop.height * extent.height
        ).integral
    }

    /// Largest rectangle with the straight image's aspect ratio inside the rotated image, centered.
    static func safeArea(for size: CGSize, rotatedExtent: CGRect, degrees: Double) -> CGRect {
        let scale = Geometry.inscribedScale(width: size.width, height: size.height, degrees: degrees)
        let safeSize = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rotatedExtent.midX - safeSize.width / 2, y: rotatedExtent.midY - safeSize.height / 2,
                      width: safeSize.width, height: safeSize.height)
    }
}

nonisolated extension CIImage {
    /// Translates the image so its extent starts at (0, 0).
    func movedToOrigin() -> CIImage {
        let origin = extent.origin
        guard origin != .zero, !extent.isInfinite else { return self }
        return transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }
}
