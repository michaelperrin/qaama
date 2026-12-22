import Foundation

/// The values the Filter panel offers for one camera setting (aperture, shutter speed, ISO), as
/// cameras mark them, and how a choice of two of them becomes the range a photo's value must fall in.
///
/// Cameras write rounded values (f/5.6 as 5.6 or 5.66, 1/125 s as 0.008) and phones uneven ones
/// (1/121 s), so the ends of a range are widened a little; the first and last values of the scale
/// stand for "or less" and "or more".
public nonisolated struct ExposureScale: Sendable {
    public enum Setting: Sendable {
        case aperture
        case shutterSpeed
        case iso
    }

    public let setting: Setting
    /// In increasing order: f-numbers, seconds, ISO speeds.
    public let values: [Double]

    /// How far beyond its ends a range reaches, as a share of the value: less than the sixth of a
    /// stop that separates the closest marked values.
    static let tolerance = 0.04

    public static let aperture = ExposureScale(setting: .aperture, values: [1, 1.2, 1.4, 1.8, 2, 2.8, 4, 5.6, 8, 11, 16, 22, 32])
    public static let shutterSpeed = ExposureScale(setting: .shutterSpeed, values: [
        1.0 / 8000, 1.0 / 4000, 1.0 / 2000, 1.0 / 1000, 1.0 / 500, 1.0 / 250, 1.0 / 125, 1.0 / 60, 1.0 / 30,
        1.0 / 15, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1, 2, 4, 8, 15, 30,
    ])
    public static let iso = ExposureScale(setting: .iso, values: [50, 100, 200, 400, 800, 1600, 3200, 6400, 12800, 25600, 51200])

    /// The whole scale: a range that asks nothing yet.
    public var full: ClosedRange<Double> {
        values[0] ... values[values.count - 1]
    }

    /// The values a photo may have to be within `chosen` (two values of the scale, in either order),
    /// ends widened, open at the ends of the scale.
    public func accepted(_ chosen: ClosedRange<Double>) -> ClosedRange<Double> {
        let lower = chosen.lowerBound <= values[0] ? 0 : chosen.lowerBound * (1 - Self.tolerance)
        let upper = chosen.upperBound >= values[values.count - 1] ? Double.infinity : chosen.upperBound * (1 + Self.tolerance)
        return lower ... upper
    }

    /// The two values of the scale a range made by `accepted` was chosen with: the panel showing
    /// filters set by other means.
    public func chosen(for accepted: ClosedRange<Double>) -> ClosedRange<Double> {
        let lower = accepted.lowerBound <= 0 ? values[0] : nearest(to: accepted.lowerBound / (1 - Self.tolerance))
        let upper = accepted.upperBound == .infinity ? values[values.count - 1] : nearest(to: accepted.upperBound / (1 + Self.tolerance))
        return min(lower, upper) ... max(lower, upper)
    }

    /// The value of the scale closest to `value`, in stops (ratios), not in differences.
    public func nearest(to value: Double) -> Double {
        values.min { abs(log($0 / value)) < abs(log($1 / value)) } ?? value
    }

    /// The value as the panel shows it: "f/2.8", "1/250 s", "800" (the row is titled ISO).
    public func label(for value: Double) -> String {
        switch setting {
        case .aperture: "f/\(value.formatted(.number.precision(.fractionLength(0 ... 1))))"
        case .shutterSpeed: value >= 1 ? "\(value.formatted(.number.precision(.fractionLength(0)))) s" : "1/\(Int((1 / value).rounded())) s"
        case .iso: "\(Int(value))"
        }
    }
}
