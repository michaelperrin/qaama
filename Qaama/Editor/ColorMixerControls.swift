import EditModel
import EditorKit
import RenderEngine
import SwiftUI

/// The controls of the Color Mixer: the hues of the photo as a small histogram, one swatch per
/// color range under it, and the hue, saturation and luminance of the range that is picked.
///
/// Given the ranges the mixer moved rather than reading the recipe, as the cards of
/// `AdjustmentsInspector` are: its sliders read their values from `model.inspector` themselves,
/// and the hues, which land after each render, are read by a view of their own.
struct ColorMixerControls: View {
    let model: EditorModel
    /// The ranges the mixer moved; nil when it is neutral.
    let ranges: Set<HSL.ColorRange>?
    @State private var range = HSL.ColorRange.red

    var body: some View {
        VStack(spacing: 6) {
            HueHistogramReader(model: model)
            ColorRangePicker(selection: $range, edited: ranges ?? [])
        }
        SliderStack {
            slider("Hue", \.hue, gradient: SliderGradients.hue(of: range))
            slider("Saturation", \.saturation, gradient: SliderGradients.saturation(of: range))
            slider("Luminance", \.luminance, gradient: SliderGradients.luminance(of: range))
        }
        if ranges != nil {
            Button("Reset Color Mixer") {
                model.adjustments.hsl = nil
                model.commitChange(named: "Reset Color Mixer")
            }
        }
    }

    /// A slider on one component of the picked range.
    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<HSLValue, Double> & Sendable, gradient: Gradient) -> some View {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[hsl: range, keyPath],
                   read: { [model, range] in (model.inspector.colorMixer?[range] ?? HSLValue())[keyPath: keyPath] }, range: HSLValue.range,
                   gradient: gradient)
            .equatable()
    }
}

/// The hues of the photo, read apart from the controls around them: they land after each render.
private struct HueHistogramReader: View {
    let model: EditorModel

    var body: some View {
        HueHistogramView(histogram: model.hueHistogram)
    }
}

/// The hues the color mixer receives, as bars in their own color, laid out so that the hues of
/// each color range stand above its swatch in `ColorRangePicker`.
struct HueHistogramView: View {
    let histogram: HueHistogram?
    @Environment(\.isEnabled) private var isEnabled

    private static let barsPerRange = 12
    /// Share of its slot a bar fills; the rest is the gap to the next one.
    private static let barFill: CGFloat = 0.6
    /// A line of every hue under the bars, so the place of a color shows even where the photo has none.
    private static let baselineHeight: CGFloat = 1

    var body: some View {
        Canvas { context, size in
            guard let histogram else { return }
            let bars = histogram.bars(perRange: Self.barsPerRange)
            let step = size.width / CGFloat(bars.count)
            let room = size.height - Self.baselineHeight
            for (index, bar) in bars.enumerated() {
                let color = SliderGradients.color(hue: bar.hue, saturation: 0.85, brightness: 1)
                let x = (CGFloat(index) + (1 - Self.barFill) / 2) * step
                let baseline = CGRect(x: x, y: room, width: step * Self.barFill, height: Self.baselineHeight)
                context.fill(Path(baseline), with: .color(color.opacity(0.55)))
                if bar.height > 0 {
                    let height = max(1, room * CGFloat(bar.height))
                    context.fill(Path(CGRect(x: x, y: room - height, width: step * Self.barFill, height: height)), with: .color(color))
                }
            }
        }
        // The same side inset as the swatch strip, so the bars stand above their swatch.
        .padding(EdgeInsets(top: 6, leading: ColorRangePicker.inset, bottom: 4, trailing: ColorRangePicker.inset))
        .frame(height: 68)
        .background(.black.opacity(0.85))
        .clipShape(.rect(cornerRadius: 6))
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel("Hues of the photo")
    }
}

/// One swatch per color range of the mixer in a segmented strip, the picked one on a raised cell.
/// A dot in a swatch marks a range that carries an adjustment: only one range shows its sliders at
/// a time.
struct ColorRangePicker: View {
    @Binding var selection: HSL.ColorRange
    let edited: Set<HSL.ColorRange>
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    /// Gap between the strip and its cells.
    static let inset: CGFloat = 2

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HSL.ColorRange.allCases, id: \.self) { range in
                let name = LocalizedStringKey(range.rawValue.capitalized)
                Button {
                    selection = range
                } label: {
                    swatch(range)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background {
                            if selection == range {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.24) : .white)
                                    .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(Text(name))
                .accessibilityValue(edited.contains(range) ? Text("Adjusted") : Text(""))
                .accessibilityAddTraits(selection == range ? .isSelected : [])
            }
        }
        .padding(Self.inset)
        .background(.primary.opacity(0.09), in: .rect(cornerRadius: 7))
        .opacity(isEnabled ? 1 : 0.5)
    }

    private func swatch(_ range: HSL.ColorRange) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(SliderGradients.color(hue: range.hue))
            .frame(width: 16, height: 16)
            .overlay {
                if edited.contains(range) {
                    // White with a dark rim: it has to show on the yellow as on the blue.
                    Circle()
                        .fill(.white)
                        .strokeBorder(.black.opacity(0.35), lineWidth: 0.5)
                        .frame(width: 6, height: 6)
                }
            }
    }
}
