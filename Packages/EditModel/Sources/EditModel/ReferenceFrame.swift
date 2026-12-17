import Foundation
import simd

/// Where the turned image lands once its perspective is corrected and it is straightened, and the
/// part of it the reference frame keeps: the largest rectangle with the image's own aspect that
/// holds no empty area.
///
/// Every coordinate here is in pixels from the turned image's center, y pointing down. The
/// perspective is a tilt of the picture's plane in front of the camera (a homography `K·R·K⁻¹`),
/// not a trapezoid drawn by hand: a corrected facade keeps its proportions. The tilt is one
/// rotation about an axis lying in the picture, so turning or mirroring the picture turns or
/// mirrors the axis, and `GeometryChange` stays exact.
public struct ReferenceFrame: Sendable {
    /// The turned image's size, in pixels.
    public let width: Double
    public let height: Double
    /// Turned image → corrected and straightened image.
    let forward: simd_double3x3
    let backward: simd_double3x3
    /// Where the turned image's corners land: top-left, top-right, bottom-right, bottom-left.
    public let corners: [SIMD2<Double>]
    /// The kept rectangle: its center, and its size as a share of the turned image's.
    public let center: SIMD2<Double>
    public let scale: Double

    /// Tilt of the picture's plane at ±100 %, in degrees.
    static let maximumTilt = 40.0

    public init(geometry: Geometry, width: Double, height: Double) {
        self.width = width
        self.height = height
        let theta = geometry.angle * .pi / 180
        // Clockwise as seen, y pointing down.
        let straighten = simd_double3x3(rows: [
            SIMD3(cos(theta), -sin(theta), 0),
            SIMD3(sin(theta), cos(theta), 0),
            SIMD3(0, 0, 1),
        ])
        var forward = straighten
        if geometry.hasPerspective, width > 0, height > 0 {
            forward = straighten * Self.tilt(vertical: geometry.verticalPerspective, horizontal: geometry.horizontalPerspective,
                                             width: width, height: height)
        }
        let halfWidth = width / 2, halfHeight = height / 2
        let imageCorners = [SIMD2(-halfWidth, -halfHeight), SIMD2(halfWidth, -halfHeight), SIMD2(halfWidth, halfHeight), SIMD2(-halfWidth, halfHeight)]
        var corners = imageCorners.map { Self.apply(forward, to: $0) }
        if geometry.hasPerspective {
            var (center, scale) = Self.largestRectangle(inside: corners, width: width, height: height)
            if scale > 1 {
                // Strong corrections stretch the near side: the frame would hold more pixels than
                // the photo has. Everything is reduced so it holds as many.
                let reduce = simd_double3x3(diagonal: SIMD3(1 / scale, 1 / scale, 1))
                forward = reduce * forward
                corners = imageCorners.map { Self.apply(forward, to: $0) }
                center /= scale
                scale = 1
            }
            self.center = center
            self.scale = scale
        } else {
            // A turned rectangle is symmetric about its center: the rectangle stays centered.
            center = .zero
            scale = Geometry.inscribedScale(width: width, height: height, degrees: geometry.angle)
        }
        self.forward = forward
        backward = forward.inverse
        self.corners = corners
    }

    /// The kept rectangle, in the same coordinates as `corners`.
    public var keptRect: (origin: SIMD2<Double>, size: SIMD2<Double>) {
        let size = SIMD2(width * scale, height * scale)
        return (center - size / 2, size)
    }

    /// A point of the turned image (unit, origin top-left) in the reference frame (unit, origin
    /// top-left). A point trimmed off comes out outside 0…1.
    public func reference(fromTurned point: UnitPoint2D) -> UnitPoint2D {
        let moved = Self.apply(forward, to: SIMD2((point.x - 0.5) * width, (point.y - 0.5) * height))
        let unit = (moved - center) / SIMD2(width * scale, height * scale) + 0.5
        return UnitPoint2D(x: unit.x, y: unit.y)
    }

    /// The inverse of `reference(fromTurned:)`.
    public func turned(fromReference point: UnitPoint2D) -> UnitPoint2D {
        let moved = center + (SIMD2(point.x, point.y) - 0.5) * SIMD2(width * scale, height * scale)
        let unit = Self.apply(backward, to: moved) / SIMD2(width, height) + 0.5
        return UnitPoint2D(x: unit.x, y: unit.y)
    }

    // MARK: - Tilt

    /// The homography that tilts the picture's plane, moved so the picture's center stays put.
    ///
    /// The focal length is the image's diagonal, a normal lens: it depends on neither the turns nor
    /// the proxy's size. Negative vertical widens the top (verticals that converged upwards, from a
    /// camera tilted up); negative horizontal makes the left side taller.
    static func tilt(vertical: Double, horizontal: Double, width: Double, height: Double) -> simd_double3x3 {
        let focal = (width * width + height * height).squareRoot()
        let limit = maximumTilt * .pi / 180
        // Rotation vector, in the picture's plane: about the x axis for vertical, the y axis for horizontal.
        let axis = SIMD3(-vertical / 100 * limit, horizontal / 100 * limit, 0)
        let angle = simd_length(axis)
        guard angle > 0 else { return matrix_identity_double3x3 }
        let rotation = simd_double3x3(simd_quatd(angle: angle, axis: axis / angle))
        let k = simd_double3x3(diagonal: SIMD3(focal, focal, 1))
        let kInverse = simd_double3x3(diagonal: SIMD3(1 / focal, 1 / focal, 1))
        let homography = k * rotation * kInverse
        let center = apply(homography, to: .zero)
        let recentered = simd_double3x3(rows: [SIMD3(1, 0, -center.x), SIMD3(0, 1, -center.y), SIMD3(0, 0, 1)]) * homography
        // Scaled so the picture's center keeps its size: the tilt moves pixels, it doesn't zoom.
        // At the center the numerator is zero, so the derivative is the upper-left block over the
        // denominator.
        let m = recentered, denominator = m[2, 2]
        let area = (m[0, 0] * m[1, 1] - m[1, 0] * m[0, 1]) / (denominator * denominator)
        guard area > 0 else { return recentered }
        let unzoom = 1 / area.squareRoot()
        return simd_double3x3(diagonal: SIMD3(unzoom, unzoom, 1)) * recentered
    }

    static func apply(_ matrix: simd_double3x3, to point: SIMD2<Double>) -> SIMD2<Double> {
        let mapped = matrix * SIMD3(point.x, point.y, 1)
        return SIMD2(mapped.x, mapped.y) / mapped.z
    }

    // MARK: - Kept rectangle

    /// The largest rectangle of aspect `width : height`, axis-aligned, inside the convex quadrilateral.
    ///
    /// A linear program in the rectangle's center and scale: for each edge, the rectangle's corner
    /// farthest across it must stay inside, which is one linear constraint. The optimum is where
    /// three of the four meet. When it isn't one point (a rectangle free to slide), the middle of
    /// the optimal ones is taken, so a symmetric picture keeps a symmetric frame.
    static func largestRectangle(inside quad: [SIMD2<Double>], width: Double, height: Double) -> (SIMD2<Double>, Double) {
        let centroid = quad.reduce(.zero, +) / Double(quad.count)
        // Each constraint: a·cx + b·cy + c·s ≤ d.
        var constraints: [SIMD4<Double>] = []
        for index in quad.indices {
            let a = quad[index], b = quad[(index + 1) % quad.count]
            var normal = simd_normalize(SIMD2(b.y - a.y, a.x - b.x))
            if simd_dot(normal, centroid - a) > 0 {
                normal = -normal
            }
            let reach = abs(normal.x) * width / 2 + abs(normal.y) * height / 2
            constraints.append(SIMD4(normal.x, normal.y, reach, simd_dot(normal, a)))
        }
        let size = max(width, height)
        var best: [(SIMD2<Double>, Double)] = []
        for skipped in constraints.indices {
            let rows = constraints.indices.filter { $0 != skipped }.map { constraints[$0] }
            let matrix = simd_double3x3(rows: rows.map { SIMD3($0.x, $0.y, $0.z) })
            // Unit normals: the determinant is in pixels, as is each constraint.
            guard abs(matrix.determinant) > 1e-9 * size else { continue }
            let solution = matrix.inverse * SIMD3(rows.map(\.w))
            guard solution.z > 0, constraints.allSatisfy({ $0.x * solution.x + $0.y * solution.y + $0.z * solution.z <= $0.w + 1e-7 * size }) else { continue }
            let candidate = (SIMD2(solution.x, solution.y), solution.z)
            if let first = best.first, candidate.1 < first.1 - 1e-9 {
                continue
            }
            if let first = best.first, candidate.1 > first.1 + 1e-9 {
                best.removeAll()
            }
            best.append(candidate)
        }
        guard !best.isEmpty else { return (.zero, 0) }
        let center = best.map(\.0).reduce(.zero, +) / Double(best.count)
        return (center, best[0].1)
    }
}
