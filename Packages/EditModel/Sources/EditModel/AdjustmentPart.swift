import Foundation

/// One card of adjustments as a whole, for what is done to it at once (bringing it back to how a
/// photo starts): a group with a switch of its own in `disabledGroups` (`AdjustmentGroup`), or one
/// of the adjustments that carry their own switch (black and white, the LUT, the vignette).
public enum AdjustmentPart: Hashable, Sendable {
    case group(AdjustmentGroup)
    case monochrome
    case lut
    case vignette

    /// Every part, in a fixed order (the groups', then the others').
    public static let allCases: [AdjustmentPart] = AdjustmentGroup.allCases.map(AdjustmentPart.group) + [.monochrome, .lut, .vignette]
}

public extension AdjustmentSet {
    /// True when the part holds nothing: no value stored and, for a group, its switch on. Touched
    /// parts are those the inspector offers to reset; a value moved back to neutral by hand is
    /// stored as absent and leaves the part untouched again.
    func isUntouched(_ part: AdjustmentPart) -> Bool {
        switch part {
        case let .group(group):
            guard isEnabled(group) else { return false }
            switch group {
            case .curves: return curves == nil
            case .colorMixer: return hsl == nil
            case .denoise: return denoise == nil
            case .selectiveClarity: return selectiveClarity == nil
            case .whiteBalance, .light, .color, .detail, .effects: return group.values.allSatisfy { self[keyPath: $0] == nil }
            }
        case .monochrome: return monochrome == nil
        case .lut: return lut == nil
        case .vignette: return vignette == nil
        }
    }

    /// Brings the part back to how a photo starts: its values absent and, for a group, switched
    /// on; black and white, the LUT and the vignette off, with their settings forgotten.
    mutating func reset(_ part: AdjustmentPart) {
        switch part {
        case let .group(group):
            for keyPath in group.values {
                self[keyPath: keyPath] = nil
            }
            switch group {
            case .curves: curves = nil
            case .colorMixer: hsl = nil
            case .denoise: denoise = nil
            case .selectiveClarity: selectiveClarity = nil
            case .whiteBalance, .light, .color, .detail, .effects: break
            }
            setEnabled(true, for: group)
        case .monochrome: monochrome = nil
        case .lut: lut = nil
        case .vignette: vignette = nil
        }
    }
}
