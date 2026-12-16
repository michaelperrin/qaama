import EditModel
import EditorKit
import SwiftUI

/// The sliders of one component of a mask, for the kinds set by numbers: a range of luminance or
/// of color. A gradient is set whole on the canvas, by its handles, and a brush is painted there.
struct MaskComponentParameters: View {
    let model: EditorModel
    let layerID: UUID
    let component: MaskComponent

    /// Whether this view shows anything for `kind`.
    static func exist(for kind: MaskKind) -> Bool {
        switch kind {
        case .luminosity, .color: true
        default: false
        }
    }

    var body: some View {
        switch component.kind {
        case let .luminosity(range):
            slider("Low", range.low, 0 ... 1, reset: 0, Self.luminosity, MaskKind.luminosity) {
                LuminosityRange(low: $1, high: max($0.high, $1), softness: $0.softness)
            }
            slider("High", range.high, 0 ... 1, reset: 1, Self.luminosity, MaskKind.luminosity) {
                LuminosityRange(low: min($0.low, $1), high: $1, softness: $0.softness)
            }
            slider("Softness", range.softness, 0 ... 1, reset: 0.2, Self.luminosity, MaskKind.luminosity) {
                LuminosityRange(low: $0.low, high: $0.high, softness: $1)
            }
        case let .color(range):
            slider("Hue", range.hue, 0 ... 360, unit: "°", reset: 210, Self.color, MaskKind.color) {
                ColorRange(hue: $1, hueRange: $0.hueRange, saturationMinimum: $0.saturationMinimum, softness: $0.softness)
            }
            slider("Range", range.hueRange, 1 ... 180, unit: "°", reset: 30, Self.color, MaskKind.color) {
                ColorRange(hue: $0.hue, hueRange: $1, saturationMinimum: $0.saturationMinimum, softness: $0.softness)
            }
            slider("Min Saturation", range.saturationMinimum, 0 ... 1, reset: 0.2, Self.color, MaskKind.color) {
                ColorRange(hue: $0.hue, hueRange: $0.hueRange, saturationMinimum: $1, softness: $0.softness)
            }
        default:
            EmptyView()
        }
    }

    private static func luminosity(_ kind: MaskKind) -> LuminosityRange? {
        if case let .luminosity(range) = kind {
            range
        } else {
            nil
        }
    }

    private static func color(_ kind: MaskKind) -> ColorRange? {
        if case let .color(range) = kind {
            range
        } else {
            nil
        }
    }

    /// A slider on one setting of the component: `set` gives the settings with the new value, from
    /// the settings as the recipe has them then (read with `settings`, put back with `kind`).
    private func slider<Settings>(_ title: LocalizedStringKey, _ value: Double, _ range: ClosedRange<Double>, unit: String = "", reset: Double,
                                  _ settings: @escaping (MaskKind) -> Settings?, _ kind: @escaping (Settings) -> MaskKind,
                                  set: @escaping (Settings, Double) -> Settings) -> some View
    {
        let model = model, layerID = layerID, componentID = component.id
        return AdjustmentSlider(title: title, value: .snapshot(value) { newValue in
            model.updateMask(layerID) { mask in
                guard let index = mask.components.firstIndex(where: { $0.id == componentID }),
                      let current = settings(mask.components[index].kind) else { return }
                mask.components[index].kind = kind(set(current, newValue))
            }
        }, range: range, unit: unit, resetValue: reset, onEditingEnded: model.commitChange)
    }
}
