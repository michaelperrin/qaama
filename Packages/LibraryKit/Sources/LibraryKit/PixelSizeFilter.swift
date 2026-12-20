import Foundation

/// How large a photo must be to be listed: its long edge, its short edge or its pixel count, at least
/// or at most a value. The comparisons include the value itself.
///
/// The size is the original's, as the photo is shown (its orientation applied, which only matters to
/// tell the edges apart): a crop in Qaama doesn't change it. The Photos library is asked about
/// `PHAsset.pixelWidth` and `pixelHeight`, which may be the edited version's for a photo edited in
/// Photos: the original's would take reading every photo's resources, 200 s for 74,000 photos.
/// PhotoKit takes the edges but refuses their product: the Photos library has no `megapixels`.
public nonisolated struct PixelSizeFilter: Hashable, Codable, Sendable {
    public enum Measure: String, CaseIterable, Codable, Sendable {
        case longEdge
        case shortEdge
        case megapixels
    }

    public enum Comparison: String, CaseIterable, Codable, Sendable {
        case atLeast
        case atMost
    }

    public var measure: Measure
    public var comparison: Comparison
    /// Pixels for an edge, millions of pixels for `megapixels`.
    public var value: Double

    public init(_ measure: Measure, _ comparison: Comparison, _ value: Double) {
        self.measure = measure
        self.comparison = comparison
        self.value = value
    }

    /// False for a photo whose size isn't known (0 by 0).
    public func matches(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        let measured = switch measure {
        case .longEdge: Double(max(width, height))
        case .shortEdge: Double(min(width, height))
        case .megapixels: Double(width) * Double(height) / 1_000_000
        }
        return comparison == .atLeast ? measured >= value : measured <= value
    }

    /// The condition on two columns (or keys) as SQLite and `NSPredicate` both read it, with the values
    /// in the order of their `placeholder`s. Written without `MAX` and `MIN`, which a PhotoKit predicate
    /// doesn't take: the long edge is at least a value when either edge is, at most when both are.
    /// A size that isn't known (null, or 0) never passes.
    func condition(width: String, height: String, placeholder: String) -> (format: String, arguments: [Double]) {
        let known = "\(width) > 0 AND \(height) > 0"
        let comparisonOperator = comparison == .atLeast ? ">=" : "<="
        switch measure {
        case .megapixels:
            return ("(\(known) AND \(width) * \(height) \(comparisonOperator) \(placeholder))", [value * 1_000_000])
        case .longEdge, .shortEdge:
            // Either edge for the long one at least or the short one at most; both edges otherwise.
            let either = (measure == .longEdge) == (comparison == .atLeast)
            let edges = "\(width) \(comparisonOperator) \(placeholder) \(either ? "OR" : "AND") \(height) \(comparisonOperator) \(placeholder)"
            return ("(\(known) AND (\(edges)))", [value, value])
        }
    }
}
