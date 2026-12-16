import EditModel
import Foundation
import Observation

/// What the adjustments inspector shows, as observed properties at the grain of its cards, kept by
/// `EditorModel` from its recipe and the layer being edited.
///
/// Observation tracks a stored property whole: a view that reads `EditorModel.recipe` (or
/// `adjustments`, computed from it) is evaluated again at every position of any slider, and so is
/// the Form around it. Here each property is assigned only when its own value changed (assigning
/// an equal value would still notify), and they come in two kinds:
///
/// - what a card lays out (its switch, whether its sliders are shown or enabled, the masked
///   layers, the editing target), read by the cards: it changes with a click, not with a drag;
/// - the values its sliders show (`whiteBalance`, `light`… `lut`), read only by each slider's
///   value and thumb, so that a slider position redraws those and lays nothing out again.
///
/// A tick on Exposure thus invalidates the Light values and nothing else. The recipe stays the one
/// truth: every property is worked out from it again at each of its changes
/// (`update(recipe:selectedLayerID:)`) and never written otherwise, so undo, presets, pasting or
/// another layer can't leave a card behind. Writes don't come through here: the inspector writes
/// through `EditorModel.adjustments` and its setters, then `commitChange()`.
@Observable
public final class InspectorState {
    /// The values of a group of single-value adjustments (`AdjustmentGroup.values`).
    public nonisolated struct SliderValues: Equatable, Sendable {
        public let group: AdjustmentGroup
        /// The group's own values; every other adjustment is absent.
        private let values: AdjustmentSet

        public init(_ group: AdjustmentGroup, of adjustments: AdjustmentSet) {
            self.group = group
            var values = AdjustmentSet()
            for keyPath in group.values {
                values[keyPath: keyPath] = adjustments[keyPath: keyPath]
            }
            self.values = values
        }

        /// One slider's value: absent reads as neutral.
        public subscript(keyPath: WritableKeyPath<AdjustmentSet, Double?>) -> Double {
            values[keyPath: keyPath] ?? 0
        }
    }

    /// Which groups are switched on, for the switches at the top of their cards.
    public nonisolated struct Switches: Equatable, Sendable {
        private var disabled: UInt16 = 0

        public init(_ adjustments: AdjustmentSet) {
            for (bit, group) in AdjustmentGroup.allCases.enumerated() where !adjustments.isEnabled(group) {
                disabled |= 1 << bit
            }
        }

        public func isEnabled(_ group: AdjustmentGroup) -> Bool {
            guard let bit = AdjustmentGroup.allCases.firstIndex(of: group) else { return true }
            return disabled & (1 << bit) == 0
        }
    }

    /// Which cards hold something (`AdjustmentSet.isUntouched`), for their reset buttons.
    public nonisolated struct TouchedParts: Equatable, Sendable {
        private var touched: UInt16 = 0

        public init(_ adjustments: AdjustmentSet) {
            for (bit, part) in AdjustmentPart.allCases.enumerated() where !adjustments.isUntouched(part) {
                touched |= 1 << bit
            }
        }

        public func contains(_ part: AdjustmentPart) -> Bool {
            guard let bit = AdjustmentPart.allCases.firstIndex(of: part) else { return false }
            return touched & (1 << bit) != 0
        }
    }

    /// What the LUT card lays out: the table chosen and the switch; the intensity is a value.
    public nonisolated struct LUTChoice: Equatable, Sendable {
        public let name: String?
        public let isEnabled: Bool
    }

    /// What the Masks card shows of a masked layer; its adjustments are the other cards'.
    public nonisolated struct MaskedLayer: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let mask: Mask?
        public let isEnabled: Bool

        public init(_ layer: AdjustmentLayer) {
            id = layer.id
            mask = layer.mask
            isEnabled = layer.isEnabled
        }

        public var name: String {
            mask?.displayName ?? "Layer"
        }
    }

    /// What the sliders edit, for the banner above them.
    public nonisolated struct EditingTarget: Equatable, Sendable {
        /// Nil for the whole photo.
        public let layerID: UUID?
        public let name: String

        public var isGlobal: Bool {
            layerID == nil
        }
    }

    // MARK: What the cards lay out

    public private(set) var switches: Switches
    /// The cards of the layer being edited that hold something to reset.
    public private(set) var touched: TouchedParts
    /// The black and white switch; nil until it is first switched on, when its mix isn't shown.
    public private(set) var monochromeSwitch: Bool?
    public private(set) var vignetteSwitch: Bool
    /// True when the vignette darkens, the only case where its highlights setting does anything.
    public private(set) var vignetteDarkens: Bool
    public private(set) var lutChoice: LUTChoice
    /// The color ranges the mixer moved, for the dots of its swatches; nil when the mixer is neutral.
    public private(set) var colorMixerRanges: Set<HSL.ColorRange>?
    /// The layers after the global one, in order.
    public private(set) var maskedLayers: [MaskedLayer]
    public private(set) var editingTarget: EditingTarget
    /// True when the layer being edited holds adjustments, which a preset can be saved from.
    public private(set) var canSavePreset: Bool
    /// True when the recipe leaves the photo as it is: nothing to revert.
    public private(set) var isIdentity: Bool
    /// True when some layer holds what the Adjustments tab set (`EditRecipe.hasAdjustments`).
    public private(set) var hasAdjustments: Bool

    // MARK: What the sliders show

    public private(set) var whiteBalance: SliderValues
    public private(set) var light: SliderValues
    public private(set) var color: SliderValues
    public private(set) var detail: SliderValues
    public private(set) var effects: SliderValues
    /// The curve editor is the card's whole content: its card reads this.
    public private(set) var curves: Curves?
    public private(set) var colorMixer: HSL?
    public private(set) var denoise: Denoise?
    public private(set) var selectiveClarity: SelectiveClarity?
    public private(set) var monochrome: Monochrome?
    public private(set) var vignette: Vignette?
    public private(set) var lut: LUT?

    /// The values of a group of single-value adjustments; nil for the groups that keep values of
    /// their own (curves, color mixer, noise reduction, selective clarity). Observation follows the one group read.
    public func sliderValues(of group: AdjustmentGroup) -> SliderValues? {
        switch group {
        case .whiteBalance: whiteBalance
        case .light: light
        case .color: color
        case .detail: detail
        case .effects: effects
        case .curves, .colorMixer, .denoise, .selectiveClarity: nil
        }
    }

    /// The adjustments the cards were last worked out from: a change that leaves them as they were
    /// (a mask moved, a crop) doesn't look at the cards.
    @ObservationIgnored private var adjustments: AdjustmentSet

    public init(recipe: EditRecipe = .identity, selectedLayerID: UUID? = nil) {
        let index = Self.layerIndex(of: selectedLayerID, in: recipe)
        let adjustments = index.map { recipe.layers[$0].adjustments } ?? recipe.global
        self.adjustments = adjustments
        switches = Switches(adjustments)
        touched = TouchedParts(adjustments)
        monochromeSwitch = adjustments.monochrome?.isEnabled
        vignetteSwitch = adjustments.vignette?.isEnabled ?? false
        vignetteDarkens = (adjustments.vignette ?? Vignette()).amount < 0
        lutChoice = LUTChoice(name: adjustments.lut?.name, isEnabled: adjustments.lut?.isEnabled ?? false)
        colorMixerRanges = adjustments.hsl.map { Set($0.values.keys) }
        maskedLayers = recipe.layers.dropFirst().map(MaskedLayer.init)
        editingTarget = Self.editingTarget(at: index, in: recipe)
        canSavePreset = !adjustments.isIdentity
        isIdentity = recipe.isIdentity
        hasAdjustments = recipe.hasAdjustments
        whiteBalance = SliderValues(.whiteBalance, of: adjustments)
        light = SliderValues(.light, of: adjustments)
        color = SliderValues(.color, of: adjustments)
        detail = SliderValues(.detail, of: adjustments)
        effects = SliderValues(.effects, of: adjustments)
        curves = adjustments.curves
        colorMixer = adjustments.hsl
        denoise = adjustments.denoise
        selectiveClarity = adjustments.selectiveClarity
        monochrome = adjustments.monochrome
        vignette = adjustments.vignette
        lut = adjustments.lut
    }

    /// The layer `id` names, if the recipe has it.
    nonisolated static func layerIndex(of id: UUID?, in recipe: EditRecipe) -> Int? {
        guard let id else { return nil }
        return recipe.layers.firstIndex { $0.id == id }
    }

    private static func editingTarget(at index: Int?, in recipe: EditRecipe) -> EditingTarget {
        guard let index else { return EditingTarget(layerID: nil, name: "Whole Photo") }
        let layer = recipe.layers[index]
        return EditingTarget(layerID: layer.id, name: layer.mask?.displayName ?? "Layer")
    }

    /// Works every property out again from `recipe`, with the sliders on the layer
    /// `selectedLayerID` (the global one when nil or gone), and assigns those that changed. Runs at
    /// every slider position: it compares, and builds nothing on the heap unless the masked layers
    /// or the mixer's ranges changed.
    func update(recipe: EditRecipe, selectedLayerID: UUID?) {
        let index = Self.layerIndex(of: selectedLayerID, in: recipe)
        let adjustments = index.map { recipe.layers[$0].adjustments } ?? recipe.global
        if adjustments != self.adjustments {
            self.adjustments = adjustments
            assign(\.switches, Switches(adjustments))
            assign(\.touched, TouchedParts(adjustments))
            assign(\.monochromeSwitch, adjustments.monochrome?.isEnabled)
            assign(\.vignetteSwitch, adjustments.vignette?.isEnabled ?? false)
            assign(\.vignetteDarkens, (adjustments.vignette ?? Vignette()).amount < 0)
            assign(\.lutChoice, LUTChoice(name: adjustments.lut?.name, isEnabled: adjustments.lut?.isEnabled ?? false))
            if !Self.ranges(of: adjustments.hsl, are: colorMixerRanges) {
                colorMixerRanges = adjustments.hsl.map { Set($0.values.keys) }
            }
            assign(\.whiteBalance, SliderValues(.whiteBalance, of: adjustments))
            assign(\.light, SliderValues(.light, of: adjustments))
            assign(\.color, SliderValues(.color, of: adjustments))
            assign(\.detail, SliderValues(.detail, of: adjustments))
            assign(\.effects, SliderValues(.effects, of: adjustments))
            assign(\.curves, adjustments.curves)
            assign(\.colorMixer, adjustments.hsl)
            assign(\.denoise, adjustments.denoise)
            assign(\.selectiveClarity, adjustments.selectiveClarity)
            assign(\.monochrome, adjustments.monochrome)
            assign(\.vignette, adjustments.vignette)
            assign(\.lut, adjustments.lut)
        }
        let masked = recipe.layers.dropFirst()
        if !maskedLayers.elementsEqual(masked, by: { $0.id == $1.id && $0.isEnabled == $1.isEnabled && $0.mask == $1.mask }) {
            maskedLayers = masked.map(MaskedLayer.init)
        }
        assign(\.editingTarget, Self.editingTarget(at: index, in: recipe))
        assign(\.canSavePreset, !adjustments.isIdentity)
        assign(\.isIdentity, recipe.isIdentity)
        assign(\.hasAdjustments, recipe.hasAdjustments)
    }

    /// Whether `ranges` are the ranges `hsl` moved, without building a set.
    private static func ranges(of hsl: HSL?, are ranges: Set<HSL.ColorRange>?) -> Bool {
        guard let hsl, let ranges else { return hsl == nil && ranges == nil }
        return hsl.values.count == ranges.count && hsl.values.keys.allSatisfy(ranges.contains)
    }

    /// Assigns `value` only when it differs: an equal value assigned would still invalidate every
    /// view that reads the property.
    private func assign<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<InspectorState, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }
}
