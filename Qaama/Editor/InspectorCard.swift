import EditModel
import EditorKit
import SwiftUI

/// Reads from the model what one card of the adjustments inspector lays out, and hands it to the
/// card as plain values, so that a change builds again only the cards it concerns.
///
/// Observation tracks a stored property whole: every view whose body reads `model.recipe` (and
/// `model.adjustments` reads it) is evaluated again at each position of any slider, and re-evaluating
/// a card lays the whole Form out again, which costs most of a frame. A card reads instead, in its
/// initializer run here, what it lays out from `model.inspector` (`InspectorState`: switches,
/// whether its sliders are shown, the masked layers), which changes with a click, never with a
/// drag; the values its sliders show are read by each slider's number and thumb alone (`CardSlider`).
/// The card, `Equatable` over what it was given, is skipped when that is the same. Neither the
/// initializer nor the card's body may read the recipe or the sliders' values, or every slider
/// position builds it again; what else they read of the model (whether a photo is open, the
/// selected layer, the undo history) changes rarely and may be read there, it keeps the card
/// current. Measured by `Benchmarks/Views` (`editor/inspector`), and checked against stale display
/// by its `editor-display` scenario.
struct CardReader<Card: View & Equatable>: View {
    let card: () -> Card

    init(_ card: @escaping () -> Card) {
        self.card = card
    }

    var body: some View {
        // Not `.equatable()`: wrapped, the card's `Section` is no longer one of the Form's, and
        // every card ends up in a single one. SwiftUI compares a view that is `Equatable` with `==`
        // by itself.
        card()
    }
}

/// A slider of an inspector card on one value of the adjustments the inspector edits, written
/// through `keyPath` (see the subscripts below) and read through `read`, which reads the value
/// from `model.inspector`: only the slider's number and thumb call it (`AdjustmentSlider`), so a
/// new value redraws those two and nothing else, the card included. `Equatable` on everything
/// else, so its card's other changes leave it be. Commits one undo step per gesture, keyboard and
/// VoiceOver increments included (`AdjustmentSlider`).
struct CardSlider: View, Equatable {
    let model: EditorModel
    let keyPath: WritableKeyPath<AdjustmentSet, Double> & Sendable
    /// Reads the value where the model keeps it for the inspector; what it reads is told by
    /// `keyPath` and `resetValue`, which the comparison looks at.
    let read: @MainActor @Sendable () -> Double
    let title: LocalizedStringKey
    let range: ClosedRange<Double>
    let unit: String
    let resetValue: Double
    let gradient: Gradient?
    /// The model counts by identity, which can be compared off the main actor: another photo's
    /// model is another slider, even where the values are the same.
    private nonisolated let identity: ObjectIdentifier

    init(_ title: LocalizedStringKey, model: EditorModel, keyPath: WritableKeyPath<AdjustmentSet, Double> & Sendable, read: @escaping @MainActor @Sendable () -> Double,
         range: ClosedRange<Double>, unit: String = "", resetValue: Double = 0, gradient: Gradient? = nil)
    {
        self.title = title
        self.model = model
        self.keyPath = keyPath
        self.read = read
        self.range = range
        self.unit = unit
        self.resetValue = resetValue
        self.gradient = gradient
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        AdjustmentSlider(title: title, value: Binding(get: read, set: { model.adjustments[keyPath: keyPath] = $0 }), range: range, unit: unit,
                         resetValue: resetValue, gradient: gradient, onEditingEnded: model.commitChange)
    }

    nonisolated static func == (lhs: CardSlider, rhs: CardSlider) -> Bool {
        lhs.identity == rhs.identity && lhs.keyPath == rhs.keyPath && lhs.title == rhs.title && lhs.range == rhs.range && lhs.unit == rhs.unit
            && lhs.resetValue == rhs.resetValue && lhs.gradient == rhs.gradient
    }
}

extension Binding {
    /// A binding on a value a view was given, which writes through `write`: for the cards of the
    /// inspector, whose bodies must not read the model (a binding read from the model is read by
    /// the control's body, which would then observe the whole recipe). Reads give the last value
    /// written, so a gesture that reads back between two of its writes, before the card is built
    /// again (a curve point added, then moved), sees its own change.
    static func snapshot(_ value: Value, write: @escaping (Value) -> Void) -> Binding {
        let latest = SnapshotValue(value)
        return Binding {
            latest.value
        } set: { newValue in
            latest.value = newValue
            write(newValue)
        }
    }
}

/// What `Binding.snapshot` reads: the value given, then the last one written.
private final class SnapshotValue<Value> {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}

/// The values of an adjustment set as the inspector's sliders show and write them, as key paths
/// for `CardSlider`: what is absent reads as its neutral value, and goes back to absent there.
nonisolated extension AdjustmentSet {
    /// A single-value adjustment, neutral at 0.
    subscript(slider keyPath: WritableKeyPath<AdjustmentSet, Double?> & Sendable) -> Double {
        get { self[keyPath: keyPath] ?? 0 }
        set { self[keyPath: keyPath] = newValue == 0 ? nil : newValue }
    }

    /// One channel of the black and white mix.
    subscript(mix keyPath: WritableKeyPath<Monochrome, Double> & Sendable) -> Double {
        get { (monochrome ?? Monochrome())[keyPath: keyPath] }
        set {
            var mix = monochrome ?? Monochrome()
            mix[keyPath: keyPath] = newValue
            monochrome = mix
        }
    }

    /// One setting of the vignette, at its default until the vignette is first switched on.
    subscript(vignette keyPath: WritableKeyPath<Vignette, Double> & Sendable) -> Double {
        get { (vignette ?? Vignette())[keyPath: keyPath] }
        set {
            var settings = vignette ?? Vignette()
            settings[keyPath: keyPath] = newValue
            vignette = settings
        }
    }

    /// One amount of the noise reduction: at `standard`, the photo's own, it is stored as absent.
    subscript(denoise keyPath: WritableKeyPath<Denoise, Double?> & Sendable, standard standard: Double) -> Double {
        get { denoise?[keyPath: keyPath] ?? standard }
        set {
            var amounts = denoise ?? Denoise()
            amounts[keyPath: keyPath] = newValue == standard ? nil : newValue
            denoise = amounts.isNeutral ? nil : amounts
        }
    }

    /// One component of a range of the color mixer; a mixer left with no value is stored as absent.
    subscript(hsl range: HSL.ColorRange, keyPath: WritableKeyPath<HSLValue, Double> & Sendable) -> Double {
        get { (hsl?[range] ?? HSLValue())[keyPath: keyPath] }
        set {
            var mixer = hsl ?? HSL()
            var value = mixer[range]
            value[keyPath: keyPath] = newValue
            mixer[range] = value
            hsl = mixer.isIdentity ? nil : mixer
        }
    }

    /// One amount of a tonal range of the selective clarity; left with no amount, it is stored as absent.
    subscript(selectiveClarity range: SelectiveClarity.TonalRange, keyPath: WritableKeyPath<SelectiveClarity.Amounts, Double> & Sendable) -> Double {
        get { (selectiveClarity ?? SelectiveClarity())[range][keyPath: keyPath] }
        set {
            var amounts = selectiveClarity ?? SelectiveClarity()
            amounts[range][keyPath: keyPath] = newValue
            selectiveClarity = amounts.isNeutral ? nil : amounts
        }
    }

    /// The intensity of the LUT; nothing to write while there is no LUT.
    var lutIntensity: Double {
        get { lut?.intensity ?? 1 }
        set { lut?.intensity = newValue }
    }
}
