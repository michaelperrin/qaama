import Foundation

/// The groups of adjustments that can be switched off as a whole, to compare a photo with and
/// without them. A group that is off keeps its values in the recipe; the engine just skips them.
///
/// Vignette, black and white and the LUT are not listed: they are off until first switched on, so
/// each carries its own switch next to its settings.
public enum AdjustmentGroup: String, CaseIterable, Codable, Sendable {
    case whiteBalance, light, curves, color, colorMixer, detail, denoise, effects, selectiveClarity

    /// The single-value adjustments of the group, in the order of `AdjustmentSet.all`. Constant
    /// lists, so reading them per slider position allocates nothing.
    public var values: [WritableKeyPath<AdjustmentSet, Double?> & Sendable] {
        switch self {
        case .whiteBalance: Self.whiteBalanceValues
        case .light: Self.lightValues
        case .color: Self.colorValues
        case .detail: Self.detailValues
        case .effects: Self.effectsValues
        case .curves, .colorMixer, .denoise, .selectiveClarity: []
        }
    }

    private static let whiteBalanceValues: [WritableKeyPath<AdjustmentSet, Double?> & Sendable] = [\.temperature, \.tint]
    private static let lightValues: [WritableKeyPath<AdjustmentSet, Double?> & Sendable] = [
        \.exposure, \.highlights, \.shadows, \.brightness, \.whites, \.blackPoint, \.contrast,
    ]
    private static let colorValues: [WritableKeyPath<AdjustmentSet, Double?> & Sendable] = [\.vibrance, \.saturation]
    private static let detailValues: [WritableKeyPath<AdjustmentSet, Double?> & Sendable] = [\.sharpness]
    private static let effectsValues: [WritableKeyPath<AdjustmentSet, Double?> & Sendable] = [\.texture, \.clarity, \.dehaze, \.grain]
}
