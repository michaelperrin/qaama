import Foundation

/// A rectangle in unit coordinates (0…1) with the origin at the top-left, as the crop UI thinks of it.
public struct UnitRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let full = UnitRect(x: 0, y: 0, width: 1, height: 1)
    /// Smallest crop allowed, as a fraction of each side.
    public static let minimumSide = 0.05

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double {
        x + width
    }

    public var maxY: Double {
        y + height
    }

    public var isFull: Bool {
        self == .full
    }

    /// Keeps the rectangle inside the unit square and no smaller than `minimumSide`.
    public func clamped() -> UnitRect {
        var rect = self
        rect.width = min(max(rect.width, Self.minimumSide), 1)
        rect.height = min(max(rect.height, Self.minimumSide), 1)
        rect.x = min(max(rect.x, 0), 1 - rect.width)
        rect.y = min(max(rect.y, 0), 1 - rect.height)
        return rect
    }
}

/// Straightening, perspective, rotation and crop. Applied before the adjustments.
///
/// The recipe mirrors, turns, corrects the perspective, straightens, then crops. The crop is
/// expressed inside the "safe area": the largest rectangle with the image's aspect ratio that fits
/// in the corrected and straightened image without showing empty corners (`ReferenceFrame`).
/// Changing the angle or the perspective therefore keeps the crop valid and proportional.
public struct Geometry: Codable, Hashable, Sendable {
    /// Straightening in degrees, positive clockwise, -45 to +45.
    public var angle: Double
    /// Whole turns, 0 to 3, clockwise.
    public var quarterTurns: Int
    public var isFlippedHorizontally: Bool
    /// Perspective correction of the picture as turned, in percent, -100 to 100: negative widens
    /// the top (verticals converging upwards), positive the bottom.
    public var verticalPerspective: Double
    /// Negative makes the left side taller, positive the right side.
    public var horizontalPerspective: Double
    /// Crop inside the safe area, origin top-left.
    public var crop: UnitRect
    /// Width / height the crop is locked to, or nil for a free crop.
    public var aspectRatio: Double?

    public static let angleRange: ClosedRange<Double> = -45 ... 45
    public static let perspectiveRange: ClosedRange<Double> = -100 ... 100
    public static let identity = Geometry()

    public init(angle: Double = 0, quarterTurns: Int = 0, isFlippedHorizontally: Bool = false,
                verticalPerspective: Double = 0, horizontalPerspective: Double = 0,
                crop: UnitRect = .full, aspectRatio: Double? = nil)
    {
        self.angle = min(max(angle, Self.angleRange.lowerBound), Self.angleRange.upperBound)
        self.quarterTurns = ((quarterTurns % 4) + 4) % 4
        self.isFlippedHorizontally = isFlippedHorizontally
        self.verticalPerspective = verticalPerspective.clamped(to: Self.perspectiveRange)
        self.horizontalPerspective = horizontalPerspective.clamped(to: Self.perspectiveRange)
        self.crop = crop.clamped()
        self.aspectRatio = aspectRatio
    }

    public var isIdentity: Bool {
        angle == 0 && quarterTurns == 0 && !isFlippedHorizontally && !hasPerspective && crop.isFull
    }

    public var hasPerspective: Bool {
        verticalPerspective != 0 || horizontalPerspective != 0
    }

    /// Same geometry without the crop: what the crop tool shows while the user drags the frame.
    public var withoutCrop: Geometry {
        var copy = self
        copy.crop = .full
        return copy
    }

    /// The same geometry passed through the initializer's limits, as a document read from disk is.
    public var clamped: Geometry {
        Geometry(angle: angle, quarterTurns: quarterTurns, isFlippedHorizontally: isFlippedHorizontally,
                 verticalPerspective: verticalPerspective, horizontalPerspective: horizontalPerspective,
                 crop: crop, aspectRatio: aspectRatio)
    }

    /// Where the turned image lands once corrected and straightened; `width` and `height` are the
    /// original's, in pixels.
    public func referenceFrame(width: Double, height: Double) -> ReferenceFrame {
        let turned = quarterTurns % 2 == 1
        return ReferenceFrame(geometry: self, width: turned ? height : width, height: turned ? width : height)
    }

    /// Where a point of the original lands in the reference frame: the image once flipped, turned,
    /// corrected and straightened, before cropping. Both points are in unit coordinates, origin
    /// top-left. `width` and `height` are the original's, in pixels: straightening depends on the
    /// aspect. A point the straightening trims off comes out outside 0…1.
    public func referencePoint(fromSource point: UnitPoint2D, width: Double, height: Double) -> UnitPoint2D {
        var x = point.x, y = point.y
        if isFlippedHorizontally {
            x = 1 - x
        }
        for _ in 0 ..< quarterTurns {
            // A quarter turn clockwise: the left edge becomes the top.
            (x, y) = (1 - y, x)
        }
        guard angle != 0 || hasPerspective, width > 0, height > 0 else { return UnitPoint2D(x: x, y: y) }
        return referenceFrame(width: width, height: height).reference(fromTurned: UnitPoint2D(x: x, y: y))
    }

    /// The inverse of `referencePoint(fromSource:width:height:)`; `width` and `height` are still the
    /// original's.
    public func sourcePoint(fromReference point: UnitPoint2D, width: Double, height: Double) -> UnitPoint2D {
        var point = point
        if angle != 0 || hasPerspective, width > 0, height > 0 {
            point = referenceFrame(width: width, height: height).turned(fromReference: point)
        }
        var x = point.x, y = point.y
        for _ in 0 ..< quarterTurns {
            (x, y) = (y, 1 - x)
        }
        if isFlippedHorizontally {
            x = 1 - x
        }
        return UnitPoint2D(x: x, y: y)
    }

    /// Scale of the largest rectangle with aspect `width : height` that fits inside that rectangle once
    /// rotated by `degrees`. 1 at 0°; a square at 45° gives 1/√2.
    public static func inscribedScale(width: Double, height: Double, degrees: Double) -> Double {
        let theta = abs(degrees) * .pi / 180
        let cosine = cos(theta), sine = sin(theta)
        guard width > 0, height > 0 else { return 1 }
        return min(width / (width * cosine + height * sine), height / (width * sine + height * cosine))
    }

    // MARK: - Serialization

    private enum CodingKeys: String, CodingKey {
        case angle, quarterTurns, isFlippedHorizontally, verticalPerspective, horizontalPerspective, crop, aspectRatio
    }

    /// The perspective is absent from the documents of photos that have none, so those documents
    /// are what they were before it existed.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        angle = try container.decode(Double.self, forKey: .angle)
        quarterTurns = try container.decode(Int.self, forKey: .quarterTurns)
        isFlippedHorizontally = try container.decode(Bool.self, forKey: .isFlippedHorizontally)
        verticalPerspective = try container.decodeIfPresent(Double.self, forKey: .verticalPerspective) ?? 0
        horizontalPerspective = try container.decodeIfPresent(Double.self, forKey: .horizontalPerspective) ?? 0
        crop = try container.decode(UnitRect.self, forKey: .crop)
        aspectRatio = try container.decodeIfPresent(Double.self, forKey: .aspectRatio)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(angle, forKey: .angle)
        try container.encode(quarterTurns, forKey: .quarterTurns)
        try container.encode(isFlippedHorizontally, forKey: .isFlippedHorizontally)
        if verticalPerspective != 0 {
            try container.encode(verticalPerspective, forKey: .verticalPerspective)
        }
        if horizontalPerspective != 0 {
            try container.encode(horizontalPerspective, forKey: .horizontalPerspective)
        }
        try container.encode(crop, forKey: .crop)
        try container.encodeIfPresent(aspectRatio, forKey: .aspectRatio)
    }
}
