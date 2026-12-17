import Foundation

/// The adjustment values of one layer. A nil field means "not touched": adding a new adjustment is
/// adding a field, with no migration. The render order is fixed by the engine, not by this struct.
public struct AdjustmentSet: Codable, Hashable, Sendable {
    /// White balance
    /// Warmer (+) or cooler (-), -1 to +1.
    public var temperature: Double?
    /// Magenta (+) or green (-), -1 to +1.
    public var tint: Double?

    /// Light
    /// Exposure compensation in EV, -3 to +3.
    public var exposure: Double?
    /// Brighter (+) or darker (-) midtones, black and white staying where they are, -1 to +1.
    public var brightness: Double?
    /// Recover (-) or lift (+) the highlights, -1 to +1.
    public var highlights: Double?
    /// Lift (+) or deepen (-) the shadows, -1 to +1.
    public var shadows: Double?
    /// Where white starts: higher (+) clips the brightest tones to white, lower (-) dims white into
    /// light gray. The counterpart of the black point, -1 to +1.
    public var whites: Double?
    /// Where black starts: deeper (-) clips the darkest tones, lifted (+) turns black into dark gray.
    public var blackPoint: Double?
    /// Contrast, -1 (flat) to +1 (punchy).
    public var contrast: Double?

    /// Color
    /// Saturation that spares already saturated colors, -1 to +1.
    public var vibrance: Double?
    /// Saturation, -1 (grayscale) to +1 (vivid).
    public var saturation: Double?

    /// Tone curves, after the light adjustments and before color.
    public var curves: Curves?
    /// Selective color (hue, saturation, luminance per color range), after the global color controls.
    public var hsl: HSL?

    /// Detail
    /// Sharpening strength, 0 to 1 (negative values soften).
    public var sharpness: Double?
    /// Noise taken out of the original as it is decoded, before everything else; nil until one of
    /// its amounts is first moved away from the photo's default. Read from the global layer only.
    public var denoise: Denoise?

    /// Effects
    /// Contrast of the fine details (pores, bark, fabric): crisper (+) or smoother (-), -1 to +1.
    public var texture: Double?
    /// Contrast of the larger shapes, mostly in the midtones: punchier (+) or softer (-), -1 to +1.
    public var clarity: Double?
    /// Texture and clarity per tonal range (shadows, midtones, highlights), on top of the two
    /// above; nil while no range has an amount.
    public var selectiveClarity: SelectiveClarity?
    /// Remove (+) or add (-) atmospheric haze, -1 to +1.
    public var dehaze: Double?
    /// Film-like grain, 0 to 1.
    public var grain: Double?
    /// Darkened or brightened corners; nil until it is first switched on.
    public var vignette: Vignette?
    /// Black and white conversion; nil until it is first switched on.
    public var monochrome: Monochrome?
    /// A look from the LUT library, after black and white (so a table can tone it) and before grain
    /// and vignette; nil until it is first switched on or given a table.
    public var lut: LUT?

    /// The groups switched off, in the order of `AdjustmentGroup`; nil when all are on, so documents
    /// that switch nothing off are what they were before the switches existed. Read and written
    /// through `isEnabled(_:)` and `setEnabled(_:for:)`.
    private var disabledGroups: [AdjustmentGroup]?

    public static let exposureRange: ClosedRange<Double> = -3 ... 3
    public static let unitRange: ClosedRange<Double> = -1 ... 1

    public init(temperature: Double? = nil, tint: Double? = nil, exposure: Double? = nil, brightness: Double? = nil,
                highlights: Double? = nil, shadows: Double? = nil, whites: Double? = nil, blackPoint: Double? = nil, contrast: Double? = nil, vibrance: Double? = nil,
                saturation: Double? = nil, sharpness: Double? = nil, denoise: Denoise? = nil, texture: Double? = nil,
                clarity: Double? = nil, dehaze: Double? = nil, grain: Double? = nil, vignette: Vignette? = nil, monochrome: Monochrome? = nil, lut: LUT? = nil,
                selectiveClarity: SelectiveClarity? = nil)
    {
        self.temperature = temperature
        self.tint = tint
        self.exposure = exposure
        self.brightness = brightness
        self.highlights = highlights
        self.shadows = shadows
        self.whites = whites
        self.blackPoint = blackPoint
        self.contrast = contrast
        self.vibrance = vibrance
        self.saturation = saturation
        self.sharpness = sharpness
        self.denoise = denoise
        self.texture = texture
        self.clarity = clarity
        self.dehaze = dehaze
        self.grain = grain
        self.vignette = vignette
        self.monochrome = monochrome
        self.lut = lut
        self.selectiveClarity = selectiveClarity
        clamp()
    }

    /// Every single-value adjustment, in the order the engine applies them.
    public static let all: [WritableKeyPath<AdjustmentSet, Double?> & Sendable] = [
        \.temperature, \.tint, \.exposure, \.highlights, \.shadows, \.brightness, \.whites, \.blackPoint, \.contrast,
        \.vibrance, \.saturation, \.sharpness, \.texture, \.clarity, \.dehaze, \.grain,
    ]

    public static let positiveRange: ClosedRange<Double> = 0 ... 1

    public static func range(of keyPath: WritableKeyPath<AdjustmentSet, Double?>) -> ClosedRange<Double> {
        switch keyPath {
        case \.exposure: exposureRange
        case \.grain: positiveRange
        default: unitRange
        }
    }

    // MARK: - Switches

    public func isEnabled(_ group: AdjustmentGroup) -> Bool {
        !(disabledGroups ?? []).contains(group)
    }

    /// Switches a group on or off. Its values are kept either way.
    public mutating func setEnabled(_ isEnabled: Bool, for group: AdjustmentGroup) {
        let disabled = AdjustmentGroup.allCases.filter { $0 == group ? !isEnabled : !self.isEnabled($0) }
        disabledGroups = disabled.isEmpty ? nil : disabled
    }

    /// What the engine applies: the same set without the values of the groups that are off.
    public var effective: AdjustmentSet {
        guard let disabledGroups else { return self }
        var set = self
        set.disabledGroups = nil
        for group in disabledGroups {
            for keyPath in group.values {
                set[keyPath: keyPath] = nil
            }
            switch group {
            case .curves: set.curves = nil
            case .colorMixer: set.hsl = nil
            case .denoise: set.denoise = nil
            case .selectiveClarity: set.selectiveClarity = nil
            default: break
            }
        }
        return set
    }

    /// True when applying the set would leave the photo unchanged: every adjustment is absent,
    /// neutral or switched off.
    public var isIdentity: Bool {
        let set = effective
        return Self.all.allSatisfy { (set[keyPath: $0] ?? 0) == 0 } && (set.curves?.isIdentity ?? true) && (set.hsl?.isIdentity ?? true)
            && (set.denoise?.isNeutral ?? true) && (set.selectiveClarity?.isNeutral ?? true) && monochrome?.isEnabled != true && (vignette?.isNeutral ?? true) && (lut?.isNeutral ?? true)
    }

    /// Brings every value back into its range and stores neutral values as absent, so equal edits give
    /// equal documents.
    public mutating func clamp() {
        for keyPath in Self.all {
            guard let value = self[keyPath: keyPath] else { continue }
            let clamped = value.clamped(to: Self.range(of: keyPath))
            self[keyPath: keyPath] = clamped == 0 ? nil : clamped
        }
        if curves?.isIdentity == true {
            curves = nil
        }
        if hsl?.isIdentity == true {
            hsl = nil
        }
        denoise = denoise?.isNeutral == true ? nil : denoise?.clamped
        selectiveClarity = selectiveClarity?.isNeutral == true ? nil : selectiveClarity?.clamped
        vignette = vignette?.clamped
        // A switch left on without a table is nothing to keep.
        lut = lut?.name == nil ? nil : lut?.clamped
        // The switches in their one order, each listed once, as `setEnabled` writes them.
        if let listed = disabledGroups {
            let disabled = AdjustmentGroup.allCases.filter(listed.contains)
            disabledGroups = disabled.isEmpty ? nil : disabled
        }
    }

    /// Kept for call sites written against the first version.
    public static var contrastRange: ClosedRange<Double> {
        unitRange
    }

    public static var saturationRange: ClosedRange<Double> {
        unitRange
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
