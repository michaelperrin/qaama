import Foundation

/// Which way a photo is shown: taller than wide, wider than tall, or both edges equal.
///
/// The orientation is the original's as the photo is shown (its EXIF orientation applied): a crop in
/// Qaama doesn't change it. The Photos library is asked about `PHAsset.pixelWidth` and `pixelHeight`,
/// which may be the edited version's for a photo edited in Photos, as for `PixelSizeFilter`.
public nonisolated enum OrientationFilter: String, CaseIterable, Codable, Sendable {
    case portrait
    case landscape
    case square

    /// False for a photo whose size isn't known (0 by 0).
    public func matches(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        return switch self {
        case .portrait: height > width
        case .landscape: width > height
        case .square: width == height
        }
    }

    /// The condition on two columns (or keys) as SQLite and `NSPredicate` both read it. A size that
    /// isn't known (null, or 0) never passes.
    func condition(width: String, height: String) -> String {
        let comparison = switch self {
        case .portrait: "\(height) > \(width)"
        case .landscape: "\(width) > \(height)"
        case .square: "\(width) == \(height)"
        }
        return "(\(width) > 0 AND \(height) > 0 AND \(comparison))"
    }
}
