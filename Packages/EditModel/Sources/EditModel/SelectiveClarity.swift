import Foundation

/// Texture and clarity set apart for the shadows, the midtones and the highlights: each tonal
/// range takes its own two amounts, on top of the texture and clarity of the whole photo, and a
/// tone between two ranges takes a blend of both.
///
/// Switched off as a group (`AdjustmentGroup.selectiveClarity`), which keeps the amounts.
public struct SelectiveClarity: Codable, Hashable, Sendable {
    public enum TonalRange: String, CaseIterable, Codable, Sendable {
        case shadows, midtones, highlights
    }

    /// What one tonal range gets, as the sliders of the same names give the whole photo: crisper
    /// (+) or smoother (-), -1 to +1 each.
    public struct Amounts: Codable, Hashable, Sendable {
        public var texture: Double
        public var clarity: Double

        public static let range: ClosedRange<Double> = -1 ... 1

        public init(texture: Double = 0, clarity: Double = 0) {
            self.texture = texture.clamped(to: Self.range)
            self.clarity = clarity.clamped(to: Self.range)
        }

        public var isNeutral: Bool {
            texture == 0 && clarity == 0
        }
    }

    public var shadows: Amounts
    public var midtones: Amounts
    public var highlights: Amounts

    public init(shadows: Amounts = Amounts(), midtones: Amounts = Amounts(), highlights: Amounts = Amounts()) {
        self.shadows = shadows
        self.midtones = midtones
        self.highlights = highlights
    }

    public subscript(range: TonalRange) -> Amounts {
        get {
            switch range {
            case .shadows: shadows
            case .midtones: midtones
            case .highlights: highlights
            }
        }
        set {
            switch range {
            case .shadows: shadows = newValue
            case .midtones: midtones = newValue
            case .highlights: highlights = newValue
            }
        }
    }

    /// True when applying it would leave the photo unchanged: no range has an amount.
    public var isNeutral: Bool {
        shadows.isNeutral && midtones.isNeutral && highlights.isNeutral
    }

    /// The same amounts with every value back in its range, for documents read from disk.
    public var clamped: SelectiveClarity {
        SelectiveClarity(shadows: Amounts(texture: shadows.texture, clarity: shadows.clarity),
                         midtones: Amounts(texture: midtones.texture, clarity: midtones.clarity),
                         highlights: Amounts(texture: highlights.texture, clarity: highlights.clarity))
    }
}
